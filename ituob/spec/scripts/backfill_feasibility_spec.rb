# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'zip'
require_relative '../../../scripts/backfill_feasibility'

RSpec.shared_context 'feasibility sample' do
  around do |example|
    Dir.mktmpdir do |dir|
      @directory = dir
      example.run
    end
  end
end

# Build a minimal OOXML fixture without external conversion tools.
module FeasibilitySpecFixture
  def modern_fixture(name = 'T-SP-OB.1163-2019.docx')
    path = File.join(@directory, name)
    paragraphs = ['GENERAL INFORMATION', 'AMENDMENTS', 'ADD country', 'SUP country', 'REP country',
                  'LIR country', 'MOD country', 'DEL country', 'XYZ country']
    xml = paragraphs.map { |text| "<w:p><w:r><w:t>#{text}</w:t></w:r></w:p>" }.join
    write_docx(path, xml)
    path
  end

  def write_docx(path, xml)
    Zip::File.open(path, create: true) do |zip|
      zip.get_output_stream('word/document.xml') { |io| io.write(document_xml(xml)) }
    end
  end

  def document_xml(paragraphs)
    <<~XML
      <w:document xmlns:w="#{Ituob::SourceDocuments::DocxReader::W_NS}"><w:body>
      #{paragraphs}
      <w:tbl><w:tr><w:tc><w:p><w:r><w:t>ADD table cell</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
      </w:body></w:document>
    XML
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'counts paragraphs, tables, headings and markers in a real modern docx, retaining unknown tokens' do
    modern_fixture
    report = described_class.build(@directory)
    file = report.fetch('files').first
    expect(file).to include('paragraphs' => 9, 'tables' => 1, 'table_rows' => 1,
                            'conversion_path' => 'docx', 'year_source' => 'filename', 'decade' => '2010s')
    expect(file['headings']).to eq('GENERAL INFORMATION' => 1, 'AMENDMENTS' => 1)
    expect(file['markers']).to eq('ADD' => 2, 'SUP' => 1, 'REP' => 1, 'LIR' => 1, 'MOD' => 1, 'DEL' => 1)
    expect(file['unknown_markers']).to eq('XYZ' => 1)
    expect(report['decades']['2010s']).to include('paragraphs' => 9, 'tables' => 1, 'unknown_markers' => { 'XYZ' => 1 })
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'routes legacy files through c5 and aggregates files in the same decade' do
    docx = modern_fixture
    File.write(File.join(@directory, '600.doc'), 'conversion stub')
    converted = Ituob::SourceDocuments::DocxReader.read(docx)
    converted.conversion = :antiword
    allow(Ituob::SourceDocuments::AntiwordConverter).to receive_messages(available?: true, read: converted)
    report = described_class.build(@directory, inventory: [{ 'number' => 600, 'expected_year' => 2011,
                                                             'year_source' => 'estimated' }])
    expect(report['files'].first).to include('conversion_path' => 'antiword', 'year_source' => 'estimated')
    expect(report['decades']['2010s']).to include('files' => 2, 'paragraphs' => 18, 'tables' => 2,
                                                  'conversion_paths' => { 'antiword' => 1, 'docx' => 1 })
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'records paragraph-only fallback and keeps undated files in an unknown bucket' do
    File.write(File.join(@directory, 'legacy.doc'), 'conversion stub')
    document = Ituob::SourceDocuments::Document.new(paragraphs: ['ADD entry'], tables: [], conversion: :antiword)
    allow(Ituob::SourceDocuments::DocReader).to receive(:read).and_return(document)
    report = described_class.build(@directory)
    expect(report['files'].first).to include('conversion_path' => 'antiword', 'tables' => 0, 'decade' => 'unknown')
    expect(report['decades']['unknown']['markers']['ADD']).to eq(1)
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'writes a YAML report and returns failure when a file cannot be read, retaining successful measurements' do
    modern_fixture
    File.write(File.join(@directory, 'broken.docx'), 'not a zip')
    inventory = File.join(@directory, 'inventory.yaml')
    output = File.join(@directory, 'output/report.yaml')
    File.write(inventory, { 'inventory' => [] }.to_yaml)
    expect(BackfillFeasibility.run(['--inventory', inventory, '--out', output, @directory])).to eq(1)
    report = YAML.safe_load_file(output)
    expect(report['files'].map { |entry| entry['status'] }).to eq(%w[ok error])
    expect(report['decades']['unknown']).to include('failed' => 1, 'successful' => 0)
    expect(report['files'].last['error']).to include('Zip::Error')
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'rejects an empty sample' do
    expect { described_class.build(@directory) }.to raise_error(ArgumentError, /No .doc/)
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  before do
    # Exercise the soffice fallback even when antiword is installed.
    allow(Ituob::SourceDocuments::AntiwordConverter).to receive(:available?).and_return(false)
  end

  it 'measures the c5 Word 97 fixture alongside a modern docx through live LibreOffice' do
    fixture = File.expand_path('../fixtures/legacy_doc/paragraph_and_table.doc', __dir__)
    skip 'c5 Word 97 fixture must be generated with textutil first' unless File.file?(fixture)
    skip 'LibreOffice is not installed' unless Ituob::SourceDocuments::LegacyDocConverter.available?

    FileUtils.cp(fixture, File.join(@directory, '600.doc'))
    modern_fixture
    report = described_class.build(@directory, inventory: [{ 'number' => 600, 'expected_year' => 1995,
                                                             'year_source' => 'estimated' }])
    legacy = report['files'].first
    expect(legacy).to include('status' => 'ok', 'paragraphs' => 1, 'tables' => 1, 'table_rows' => 2,
                              'conversion_path' => 'soffice', 'decade' => '1990s')
    expect(report['files'].last['markers']['ADD']).to eq(2)
    expect(report['files'].last['unknown_markers']).to eq('XYZ' => 1)
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'measures the WinWord 2.0 issue 597 fixture through antiword alongside a modern docx' do
    skip 'antiword is not installed' unless Ituob::SourceDocuments::AntiwordConverter.available?

    fixture = File.expand_path('../fixtures/legacy_doc/T-SP-OB.597-1995-MSW-E.doc', __dir__)
    FileUtils.cp(fixture, File.join(@directory, File.basename(fixture)))
    modern_fixture
    report = described_class.build(@directory)
    legacy, modern = report.fetch('files').sort_by { |file| file.fetch('number') }
    expect(legacy).to include('number' => 597, 'status' => 'ok', 'paragraphs' => 383, 'tables' => 0,
                              'table_rows' => 0, 'conversion_path' => 'antiword', 'decade' => '1990s')
    expect(modern['markers']['ADD']).to eq(2)
    expect(modern['unknown_markers']).to eq('XYZ' => 1)
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'takes the year from a date-only filename without assigning an issue number' do
    modern_fixture('2019-05.docx')
    report = described_class.build(@directory)

    expect(report.fetch('files').first).to include(
      'number' => nil, 'year' => 2019, 'year_source' => 'filename', 'decade' => '2010s'
    )
  end

  it 'ignores Word lock files when reporting a staged sample through the CLI' do
    docx = modern_fixture
    File.write(File.join(@directory, '~$lock.docx'), 'Word owner data')
    output = File.join(@directory, 'report.yaml')

    expect(BackfillFeasibility.run(['--out', output, @directory])).to eq(0)
    files = YAML.safe_load_file(output).fetch('files')
    expect(files.map { |entry| entry.fetch('path') }).to eq([docx])
  end
end

RSpec.describe BackfillFeasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'reports a missing inventory key in one line without writing a report' do
    modern_fixture
    inventory = File.join(@directory, 'inventory.yaml')
    output = File.join(@directory, 'report.yaml')
    File.write(inventory, "foo: 1\n")
    script = File.expand_path('../../../scripts/backfill_feasibility.rb', __dir__)

    _, stderr, status = Open3.capture3(RbConfig.ruby, script, '--inventory', inventory, '--out', output, @directory)

    expect(status.exitstatus).to eq(1)
    expect(stderr.lines).to eq(["Invalid inventory #{inventory}: expected an inventory list\n"])
    expect(File).not_to exist(output)
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'counts headings with repeated spaces under their canonical name' do
    path = File.join(@directory, '600.docx')
    write_docx(path, '<w:p><w:r><w:t>GENERAL  INFORMATION</w:t></w:r></w:p>')

    file = described_class.build(@directory).fetch('files').first
    expect(file.fetch('headings')).to eq('GENERAL INFORMATION' => 1)
  end

  it 'retains hyphenated and suffixed action markers as unknown tokens' do
    path = File.join(@directory, '600.docx')
    write_docx(path, '<w:p><w:r><w:t>ADD-x</w:t></w:r></w:p><w:p><w:r><w:t>ADDED x</w:t></w:r></w:p>')

    file = described_class.build(@directory).fetch('files').first
    expect(file.fetch('unknown_markers')).to eq('ADD-x' => 1, 'ADDED' => 1)
    expect(file.fetch('markers').fetch('ADD')).to eq(1) # The table cell contains a plain ADD.
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'treats a bare year as a date, even when that number exists in the inventory' do
    modern_fixture('1995.docx')
    report = described_class.build(@directory, inventory: [{ 'number' => 1995, 'expected_year' => 2025 }])

    expect(report.fetch('files').first).to include(
      'number' => nil, 'year' => 1995, 'year_source' => 'filename', 'decade' => '1990s'
    )
  end

  it 'uses an explicit OB prefix to distinguish an issue number from a year' do
    modern_fixture('T-SP-OB.1995.docx')
    report = described_class.build(@directory, inventory: [{ 'number' => 1995, 'expected_year' => 2025,
                                                             'year_source' => 'estimated' }])

    expect(report.fetch('files').first).to include(
      'number' => 1995, 'year' => 2025, 'year_source' => 'estimated', 'decade' => '2020s'
    )
  end
end

RSpec.describe BackfillFeasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'selects inventory numbers recursively and excludes other issues without duplicating repeated selections' do
    FileUtils.mkdir_p(File.join(@directory, 'legacy/1990s'))
    legacy = modern_fixture('legacy/1990s/T-SP-OB.600-1995.docx')
    modern = modern_fixture
    modern_fixture('T-SP-OB.1164-2019.docx')
    inventory = File.join(@directory, 'inventory.yaml')
    output = File.join(@directory, 'report.yaml')
    File.write(inventory, { 'inventory' => [{ 'number' => 600 }, { 'number' => 1163 }] }.to_yaml)

    status = described_class.run(['--inventory', inventory, '--staging-dir', @directory,
                                  '--out', output, '600', '1163', '600'])

    expect(status).to eq(0)
    report = YAML.safe_load_file(output)
    expect(report.fetch('files').map { |entry| entry.fetch('path') }).to contain_exactly(legacy, modern)
    expect(report.fetch('decades').keys).to contain_exactly('1990s', '2010s')
  end

  it 'rejects requested numbers missing from the inventory' do
    modern_fixture
    expect do
      Backfill::Feasibility.build(@directory, inventory: [{ 'number' => 1163 }], numbers: [600, 1163])
    end.to raise_error(ArgumentError, 'Numbers absent from inventory: 600')
  end

  it 'reports requested inventory numbers with no staged document instead of silently omitting them' do
    modern_fixture
    expect do
      Backfill::Feasibility.build(@directory, inventory: [{ 'number' => 600 }, { 'number' => 1163 }], numbers: [600, 1163])
    end.to raise_error(ArgumentError, 'No staged .doc or .docx for inventory numbers: 600')
  end

  it 'rejects mixed directory and number arguments' do
    expect { described_class.options([@directory, '600']) }.to raise_error(ArgumentError, /Usage:/)
  end
end

RSpec.describe BackfillFeasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  def class_b_refs
    %w[600-1995 601-1995].each do |name|
      FileUtils.mkdir_p(File.join(@directory, 'refs/OB-issues', "T-SP-OB.#{name}"))
    end
    modern_fixture('refs/OB-issues/T-SP-OB.600-1995/T-SP-OB.600-1995-MSW-E.docx')
    modern_fixture('refs/OB-issues/T-SP-OB.600-1995/T-SP-OB.600-1995-MSW-F.docx')
    File.write(File.join(@directory, 'refs/OB-issues/T-SP-OB.601-1995/T-SP-OB.601-1995-PDF-E.pdf'), '%PDF')
    File.join(@directory, 'refs')
  end

  def class_b_inventory
    path = File.join(@directory, 'inventory.yaml')
    entries = [{ 'number' => 600, 'class' => 'b', 'expected_year' => 1995 },
               { 'number' => 601, 'class' => 'b', 'expected_year' => 1995, 'year_source' => 'estimated' },
               { 'number' => 669, 'class' => 'a', 'expected_year' => 2001 }]
    File.write(path, "# service-publications-refs commit: abc123\n#{{ 'inventory' => entries }.to_yaml}")
    path
  end

  it 'measures one English original per class b issue and keeps PDF-only issues as no_text_source rows' do
    refs = class_b_refs
    output = File.join(@directory, 'report.yaml')
    stub_const('ENV', ENV.to_h.merge('SERVICE_PUBLICATIONS_REFS_ROOT' => refs))

    expect(described_class.run(['--class-b', '--inventory', class_b_inventory, '--out', output])).to eq(0)

    text = File.read(output)
    expect(text).to include("# service-publications-refs commit: abc123\n")
    files = YAML.safe_load(text).fetch('files')
    expect(files.map { |entry| [entry['number'], entry['status'], entry['path']] }).to eq(
      [[600, 'ok', 'T-SP-OB.600-1995/T-SP-OB.600-1995-MSW-E.docx'], [601, 'no_text_source', nil]]
    )
    expect(files.last).to include('decade' => '1990s', 'year_source' => 'estimated', 'note' => /PDF only/)
    expect(YAML.safe_load(text).dig('decades', '1990s')).to include('files' => 2, 'successful' => 1, 'failed' => 0,
                                                                    'no_text_source' => 1)
  end

  it 'stops a class b run before writing when a .doc original needs antiword and antiword is missing' do
    refs = class_b_refs
    File.write(File.join(refs, 'OB-issues/T-SP-OB.601-1995/T-SP-OB.601-1995-MSW-E.doc'), 'legacy')
    output = File.join(@directory, 'report.yaml')
    stub_const('ENV', ENV.to_h.merge('SERVICE_PUBLICATIONS_REFS_ROOT' => refs))
    allow(Ituob::SourceDocuments::AntiwordConverter).to receive(:available?).and_return(false)

    expect do
      described_class.run(['--class-b', '--inventory', class_b_inventory, '--out', output])
    end.to raise_error(ArgumentError, /antiword is not on PATH/)
    expect(File).not_to exist(output)
  end

  it 'needs SERVICE_PUBLICATIONS_REFS_ROOT for a class b run' do
    stub_const('ENV', ENV.to_h.except('SERVICE_PUBLICATIONS_REFS_ROOT'))
    expect { described_class.options(['--class-b']) }.to raise_error(ArgumentError, /SERVICE_PUBLICATIONS_REFS_ROOT/)
  end
end

RSpec.describe Backfill::Feasibility do
  include_context 'feasibility sample'
  include FeasibilitySpecFixture

  it 'retains slash, digit, star and closing-parenthesis marker variants in file and decade reports' do
    tokens = %w[ADD/SUP ADD1 ADD* ADD)]
    xml = tokens.map { |token| "<w:p><w:r><w:t>#{token} country</w:t></w:r></w:p>" }.join
    write_docx(File.join(@directory, '1995.docx'), xml)

    report = described_class.build(@directory)
    file = report.fetch('files').first
    expect(file.fetch('unknown_markers')).to eq(tokens.to_h { |token| [token, 1] })
    expect(file.fetch('markers')).to eq('ADD' => 1, 'SUP' => 0, 'REP' => 0, 'LIR' => 0, 'MOD' => 0, 'DEL' => 0)
    expect(report.fetch('decades').fetch('1990s').fetch('unknown_markers')).to eq(file.fetch('unknown_markers'))
  end

  it 'excludes bare ITU and THE without affecting known marker counts or other unknown tokens' do
    path = File.join(@directory, '1995.docx')
    paragraphs = ['ITU something', 'THE end', 'XYZ country']
    xml = paragraphs.map { |line| "<w:p><w:r><w:t>#{line}</w:t></w:r></w:p>" }.join
    write_docx(path, xml)

    file = described_class.build(@directory).fetch('files').first
    expect(file.fetch('unknown_markers')).to eq('XYZ' => 1)
    expect(file.fetch('markers')).to eq('ADD' => 1, 'SUP' => 0, 'REP' => 0, 'LIR' => 0, 'MOD' => 0, 'DEL' => 0)
  end
end
