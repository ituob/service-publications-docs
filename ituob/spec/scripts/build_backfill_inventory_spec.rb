# frozen_string_literal: true

require 'spec_helper'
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
  let(:output) { described_class.build(root) }
  let(:inventory) { YAML.safe_load(output).fetch('inventory') }
  let(:entries) { inventory.to_h { |entry| [entry.fetch('number'), entry] } }

  it 'has 1343 entries with one class each and class a exactly the held set' do
    expect(inventory.map { |e| e['number'] }).to eq((1..1343).to_a)
    held = [669] + (955..965).to_a + (967..1343).to_a
    expect(held.size).to eq(389)
    expect(inventory.select { |e| e['class'] == 'a' }.map { |e| e['number'] }).to eq(held)
  end

  it 'classifies the 387 refs issues outside the corpus as b, including the ZIP-only issue 777' do
    refs_only = (567..668).to_a + (670..954).to_a
    expect(inventory.select { |e| e['class'] == 'b' }.map { |e| e['number'] }).to eq(refs_only)
    expect(entries[777]['evidence']).to include(
      'T-SP-OB.777-2002-ZIP-E.zip', 'T-SP-OB.777-2002-ZIP-F.zip', 'T-SP-OB.777-2002-ZIP-S.zip'
    )
  end

  it 'records the empty page for 966 and the dead link for corpus issue 1248' do
    expect(entries[966]).to include('class' => 'c', 'evidence' => include('page with no documents'))
    expect(entries[1248]).to include('class' => 'a', 'note' => 'dead link OAS-NC-S.pdf, otherwise complete')
  end

  it 'leaves issues 1–566 unresolved for the deeper archive' do
    expect(entries.values_at(*(1..566))).to all(
      include('class' => 'unresolved', 'route' => 'not in online catalog; deeper archive')
    )
  end

  it 'identifies the refs snapshot commit in the inventory header' do
    snapshot = JSON.parse(File.read(File.join(root, Backfill::RefsHoldings::OUTPUT_PATH)))
    expect(output.lines.take_while { |line| line.start_with?('#') }).to include(
      "# service-publications-refs commit: #{snapshot.fetch('refs_commit')}\n"
    )
  end

  it 'is byte-identical on a rerun and matches the committed file' do
    first = described_class.build(root)
    expect(described_class.build(root)).to eq(first)
    expect(File.read(File.join(root, 'docs/backfill/inventory.yaml'))).to eq(first)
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
