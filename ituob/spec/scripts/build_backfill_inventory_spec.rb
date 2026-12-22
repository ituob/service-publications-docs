# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'yaml'
require 'tmpdir'
require 'rbconfig'
require_relative '../../../scripts/build_backfill_inventory'

RSpec.describe Backfill::Inventory do
  let(:held) { { 669 => '1998-06-01', 955 => '2010-05-01T00:00:00.000Z', 967 => '2010-11-01T11:40:24.377Z' } }
  let(:entries) { described_class.classify(held).to_h { |e| [e['number'], e] } }

  it 'classifies held numbers a and everything else unresolved, never b/c/d' do
    expect(entries.size).to eq(1343)
    expect(entries.values.map { |e| e['class'] }.uniq.sort).to eq(%w[a unresolved])
    expect(entries.select { |_, e| e['class'] == 'a' }.keys).to eq([669, 955, 967])
  end

  it 'takes the year of a held issue from publication_date' do
    expect(entries[955]).to include('expected_year' => 2010, 'year_source' => 'publication_date')
  end

  it 'estimates an absent number between two dated held issues' do
    # 955 is 2010-05; 12 issues later is 2010-11, 24 issues later 2011-05
    expect(entries[966]).to include('class' => 'unresolved', 'expected_year' => 2010, 'year_source' => 'estimated')
    expect(entries[961]['expected_year']).to eq(2010)
  end

  it 'estimates below 669 backwards at 24 issues a year' do
    # 669 is 1998-06; 24 issues earlier is 1997-06, 669 issues earlier (no. 1) about 1970
    expect(entries[645]).to include('expected_year' => 1997, 'year_source' => 'estimated')
    expect(entries[1]['expected_year']).to eq(1970)
  end
end

RSpec.describe BuildBackfillInventory do
  let(:root) { File.expand_path('../../..', __dir__) }
  let(:inventory) { YAML.safe_load(described_class.build(root))['inventory'] }

  let(:classes) { inventory.to_h { |e| [e['number'], e['class']] } }

  it 'has 1343 entries with one class each and class a exactly the held set' do
    expect(inventory.map { |e| e['number'] }).to eq((1..1343).to_a)
    held = [669] + (955..965).to_a + (967..1343).to_a
    expect(held.size).to eq(389)
    expect(inventory.select { |e| e['class'] == 'a' }.map { |e| e['number'] }).to eq(held)
  end

  it 'classifies the refs-held issues 567-668 and 670-954 as b, except 777, and 966 as c' do
    # 777 has no files in the refs manifest, so it has no evidence for class b.
    expected_b = (567..668).to_a + (670..954).to_a - [777]
    expect(classes.select { |_, klass| klass == 'b' }.keys).to eq(expected_b)
    expect(classes[777]).to eq('unresolved')
    expect(classes[966]).to eq('c')
  end

  it 'keeps every number that is not a, b or 966 unresolved' do
    others = classes.reject { |number, klass| klass == 'a' || klass == 'b' || number == 966 }
    expect(others.values.uniq).to eq(['unresolved'])
    expect(others.keys).to include(*(1..566), 777)
  end

  it 'keeps issues 1-566 unresolved and gives every class b entry refs files as evidence' do
    expect(classes.values_at(*(1..566)).uniq).to eq(['unresolved'])
    classes_present = classes.values.uniq.sort
    expect(classes_present).to eq(%w[a b c unresolved])
    inventory.select { |e| e['class'] == 'b' }.each do |entry|
      expect(entry['evidence'].drop(1)).to all(match(/\AT-SP-OB\.#{entry['number']}-\d{4}-.+\.(doc|docx|pdf)\z/i))
    end
  end

  it 'is byte-identical on a rerun and matches the committed file' do
    first = described_class.build(root)
    expect(described_class.build(root)).to eq(first)
    expect(File.read(File.join(root, 'docs/backfill/inventory.yaml'))).to eq(first)
  end
end

RSpec.describe BuildBackfillInventory, 'committed class b reports' do
  let(:backfill) { File.expand_path('../../../docs/backfill', __dir__) }
  let(:class_b) do
    YAML.safe_load_file(File.join(backfill, 'inventory.yaml')).fetch('inventory')
        .select { |entry| entry['class'] == 'b' }.map { |entry| entry['number'] }
  end
  let(:refs_commit) { JSON.parse(File.read(File.join(backfill, 'refs-holdings.json'))).fetch('refs_commit') }
  let(:feasibility) { File.read(File.join(backfill, 'feasibility-report.yaml')) }
  let(:coverage) { File.read(File.join(backfill, 'register-coverage.yaml')) }

  it 'measures every class b issue in feasibility-report.yaml and explains every row that is not ok' do
    files = YAML.safe_load(feasibility).fetch('files')
    expect(feasibility).to include("# service-publications-refs commit: #{refs_commit}\n")
    expect(files.map { |entry| entry['number'] }.uniq).to match_array(class_b)
    files.reject { |entry| entry['status'] == 'ok' }.each do |entry|
      expect(entry['error'] || entry['note']).to be_a(String).and(satisfy { |text| !text.strip.empty? })
    end
  end

  it 'lists every class b issue and every register found with counts in register-coverage.yaml' do
    report = YAML.safe_load(coverage)
    expect(coverage).to include("# service-publications-refs commit: #{refs_commit}\n")
    expect(report.fetch('issues').map { |issue| issue['number'] }).to match_array(class_b)
    found = report['issues'].flat_map { |issue| issue['targets'].map { |target| target['register'] } }.uniq
    expect(report.fetch('registers').keys).to match_array(found)
    report['registers'].each_value do |counts|
      expect(counts.keys).to contain_exactly('tables', 'issues', 'supported', 'unsupported', 'rows')
    end
    report['issues'].reject { |issue| issue['status'] == 'ok' }.each { |issue| expect(issue['note']).to be_a(String) }
  end

  it 'fills the 1990s and 2000s sections of feasibility.adoc from the live run' do
    adoc = File.read(File.join(backfill, 'feasibility.adoc'))
    decades = YAML.safe_load(feasibility).fetch('decades')
    { '1990s' => '=== 1990s', '2000s' => '=== 2000s (comparison)' }.each do |decade, heading|
      section = adoc[/^#{Regexp.escape(heading)}\n(.*?)(?=^=== )/m, 1]
      counts = decades.fetch(decade)
      expect(section).to include("#{counts['successful']} of #{counts['files']}")
      expect(section).not_to match(/TBD|not been taken|unassessed/)
    end
  end
end

RSpec.describe BuildBackfillInventory, 'with a synthetic refs manifest' do
  let(:root) { File.expand_path('../../..', __dir__) }
  let(:manifest) { File.expand_path('../fixtures/backfill-refs.sha256', __dir__) }
  let(:sha) { 'f' * 40 }
  let(:output) do
    Dir.mktmpdir do |docs|
      BackfillRefsSpecFixture.prepare_snapshot(docs, root, manifest, sha)
      described_class.build(docs)
    end
  end
  let(:entries) { YAML.safe_load(output)['inventory'].to_h { |entry| [entry['number'], entry] } }

  it 'records the refs commit and classifies refs files, missing issues, and corpus issues' do
    expect(output).to include("# service-publications-refs commit: #{sha}\n")
    expect(entries[600]).to include('class' => 'b', 'evidence' => include('ob-issues/600/synthetic.pdf'))
    expect(entries[601]).to include('class' => 'unresolved')
    expect(entries[669]).to include('class' => 'a', 'distribution_only' => ['ob-issues/669/synthetic.pdf'])
  end

  it 'applies recorded dispositions over the inferred classes' do
    expect(entries[966]).to include('class' => 'c', 'evidence' => include('page with no documents'))
    expect(entries[1248]).to include('class' => 'a', 'note' => 'dead link OAS-NC-S.pdf, otherwise complete')
    expect(entries.values_at(*(1..566))).to all(
      include('class' => 'unresolved', 'route' => 'not in online catalog; deeper archive')
    )
  end
end

# Create a temporary refs checkout with a committed synthetic manifest.
module BackfillRefsSpecFixture
  def self.prepare_snapshot(docs, root, manifest, sha)
    snapshot = File.join(docs, Backfill::RefsHoldings::OUTPUT_PATH)
    FileUtils.mkdir_p(File.dirname(snapshot))
    FileUtils.cp(File.join(root, 'docs/backfill/dispositions.yaml'), File.dirname(snapshot))
    File.symlink(File.join(root, 'ob-issues'), File.join(docs, 'ob-issues'))
    File.write(snapshot, JSON.generate('refs_commit' => sha, 'holdings' => Backfill::RefsHoldings.read(manifest)))
  end

  def self.prepare_refs(refs, fixture)
    Backfill::RefsHoldings.git(refs, 'init', '--quiet')
    manifest = File.join(refs, 'issues.sha256')
    FileUtils.cp(fixture, manifest)
    Backfill::RefsHoldings.git(refs, 'add', 'issues.sha256')
    Backfill::RefsHoldings.git(refs, '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                               '-c', 'commit.gpgsign=false', 'commit', '--quiet', '-m', 'Synthetic manifest')
    File.write(manifest, "dirty working tree\n")
    Backfill::RefsHoldings.git(refs, 'rev-parse', 'HEAD').strip
  end
end

RSpec.describe Backfill::RefsHoldings do
  let(:root) { File.expand_path('../../..', __dir__) }
  let(:fixture) { File.expand_path('../fixtures/backfill-refs.sha256', __dir__) }

  it 'imports the committed refs manifest and builds classified entries from the snapshot' do
    Dir.mktmpdir do |checkout|
      refs = File.join(checkout, 'refs')
      docs = File.join(checkout, 'docs')
      snapshot = File.join(docs, described_class::OUTPUT_PATH)
      FileUtils.mkdir_p([refs, File.dirname(snapshot)])
      FileUtils.cp(File.join(root, 'docs/backfill/dispositions.yaml'), File.dirname(snapshot))
      sha = BackfillRefsSpecFixture.prepare_refs(refs, fixture)

      importer = File.join(root, 'scripts/backfill/import_refs_holdings.rb')
      _, error, status = Open3.capture3(
        { 'SERVICE_PUBLICATIONS_REFS_ROOT' => refs }, RbConfig.ruby, importer, 'issues.sha256', chdir: docs
      )
      expect(status.success?).to be(true), error
      expect(JSON.parse(File.read(snapshot))).to include(
        'refs_commit' => sha, 'holdings' => include('600' => { 'ob-issues/600/synthetic.pdf' => 'a' * 64 })
      )
      output = BuildBackfillInventory.build(docs)
      expect(output).to include("# service-publications-refs commit: #{sha}\n")
      entries = YAML.safe_load(output)['inventory'].to_h { |entry| [entry['number'], entry] }
      expect(entries[600]).to include('class' => 'b', 'evidence' => include('ob-issues/600/synthetic.pdf'))
      expect(entries[966]).to include('class' => 'c', 'evidence' => include('page with no documents'))
    end
  end
end
