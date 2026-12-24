# frozen_string_literal: true

require 'spec_helper'
require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'yaml'
require_relative '../../../scripts/backfill/transcribe_issue'

RSpec.describe TranscribeIssue do # rubocop:disable Metrics/BlockLength
  let(:repo_root) { File.expand_path('../../..', __dir__) }
  let(:original) { File.join(repo_root, 'ituob/spec/fixtures/legacy_doc/T-SP-OB.597-1995-MSW-E.doc') }
  let(:legacy_fixtures) { File.join(repo_root, 'ituob/spec/fixtures/legacy') }
  let(:supported_text) do
    <<~TEXT
      P 3-4 Exampleland LIR
      | Country or area | Company name and address | IIN |
      | Exampleland | Example Telecom | 89 99 01 |
      | Exampleland | Example Telecom | 89 99 02 |
      List No. 12
      Exampleland ADD
      | ISPC | Signalling point name | Operator |
      | 2-100-1 | Town Centre | Example Operator |
    TEXT
  end
  let(:text) do
    <<~TEXT
      Operational Bulletin No. 597
      GENERAL INFORMATION
      TELEPHONE SERVICE
      Exampleland, Ministry of Communications: new dialling plan.
      AMENDMENTS TO SERVICE PUBLICATIONS
      #{supported_text}
      P 7 Exampleland ADD
      | Code | Service | Remarks |
      | 12 | Telex | none |
      P 9 Otherland CHG
      | Country or area | Company name and address | IIN |
      | Otherland | Other Telecom | 89 98 01 |
    TEXT
  end

  def reader_for(body)
    Class.new do
      define_singleton_method(:read) do |path|
        Ituob::SourceDocuments::Document.new(source_path: path, paragraphs: body.lines(chomp: true),
                                             tables: [], conversion: :antiword)
      end
    end
  end

  def write_refs(root, sha256: Digest::SHA256.file(original).hexdigest)
    folder = FileUtils.mkdir_p(File.join(root, 'OB-issues', 'T-SP-OB.597-1995')).first
    FileUtils.cp(original, folder)
    index = { 597 => 1995, 669 => 1998 }.to_h do |number, year|
      [number.to_s, { 'year' => year, 'url' => "https://example.invalid/#{number}" }]
    end
    File.write(File.join(root, 'OB-issues', 'index.json'), JSON.generate(index))
    rows = %w[E F].map do |language|
      { 'issue' => 597, 'year' => 1995, 'file' => "T-SP-OB.597-1995-MSW-#{language}.doc", 'sha256' => sha256 }
    end
    File.write(File.join(root, 'OB-issues', 'manifest.jsonl'), rows.map { |row| "#{JSON.generate(row)}\n" }.join)
  end

  def write_inventory(path)
    rows = [{ 'number' => 597, 'class' => 'unresolved' }, { 'number' => 669, 'class' => 'a' }]
    File.write(path, YAML.dump('inventory' => rows))
  end

  def load(name)
    YAML.safe_load_file(File.join(@issue_dir, name))
  end

  def transcribe(*numbers, reader:)
    described_class.run([*numbers.map(&:to_s), '--out', @data, '--refs', @refs, '--inventory', @inventory],
                        reader: reader)
  end

  def run_build
    scratch = FileUtils.mkdir_p(File.join(@dir, 'repo', 'scripts')).first
    FileUtils.cp(File.join(repo_root, 'scripts/build_ob_issues.rb'), scratch)
    File.symlink(File.join(repo_root, 'ituob'), File.join(@dir, 'repo', 'ituob'))
    env = { 'ITU_OB_DATA_ROOT' => @data, 'OB_ISSUES_OUT_PATH' => @out, 'CUTOVER_EDITION' => nil }
    _out, err, status = Open3.capture3(env, RbConfig.ruby, File.join(scratch, 'build_ob_issues.rb'))
    expect(status.success?).to be(true), err
  end

  def built_files
    Dir.glob('*/[0-9][0-9][0-9]-*.yaml', base: File.join(@out, '597')).sort
  end

  # build_ob_issues writes one file per parsed action (one per E.118 row);
  # a legacy patch holds every row of its printed table.
  def built_patches
    built_files.map { |relative| YAML.safe_load_file(File.join(@out, '597', relative)) }
               .group_by { |patch| [patch.dig('data', '_class'), patch['type']] }
               .map { |key, patches| [*key, patches.flat_map { |patch| patch.dig('data', 'entries') }] }
  end

  def summarize(patches)
    patches.map { |patch| [patch.dig('data', '_class'), patch['type'], patch.dig('data', 'entries')] }
  end

  around do |example|
    Dir.mktmpdir('transcribe-issue') do |dir|
      @dir = dir
      @refs = File.join(dir, 'refs')
      @data = File.join(dir, 'itu-ob-data')
      @out = File.join(dir, 'ob-issues')
      @inventory = File.join(dir, 'inventory.yaml')
      @issue_dir = File.join(@data, 'issues', '597')
      write_refs(@refs)
      write_inventory(@inventory)
      example.run
    end
  end

  it 'writes meta, amendments, general and a report with the refs provenance' do
    expect(transcribe(597, reader: reader_for(text))).to eq([@issue_dir])

    expect(load('meta.yaml')).to eq('id' => 597, 'publication_year' => 1995, 'languages' => { 'en' => true })
    general = load('general.yaml').fetch('messages')
    expect(general.map { |message| [message['type'], message.dig('title', 'en')] })
      .to eq([%w[custom TELEPHONE\ SERVICE]])
    report = load('transcription-report.yaml')
    expect(report.fetch('source')).to eq(
      'file' => 'T-SP-OB.597-1995-MSW-E.doc', 'sha256' => Digest::SHA256.file(original).hexdigest,
      'url' => 'https://example.invalid/597', 'conversion' => 'antiword'
    )
    expect(report.fetch('summary')).to eq('supported' => 2, 'verbatim' => 2, 'failed' => 1, 'unknown_markers' => 1)
    expect(report.fetch('blocks').map { |block| block.values_at('status', 'heading') }).to eq(
      [%w[verbatim Operational\ Bulletin\ No.\ 597],
       %w[supported P\ 3-4\ Exampleland\ LIR], %w[supported List\ No.\ 12],
       %w[verbatim P\ 7\ Exampleland\ ADD], %w[failed P\ 9\ Otherland\ CHG]]
    )
    expect(report.fetch('unknown_markers')).to eq([{ 'raw_marker' => 'CHG', 'issue_number' => 597, 'era' => 'nineties',
                                                     'reason' => 'not in c6 catalogue (not yet assessed)' }])
  end

  it 'keeps an unsupported table verbatim as a textual amendment' do
    transcribe(597, reader: reader_for(text))

    messages = load('amendments.yaml').fetch('messages')
    expect(messages.map { |message| message.dig('target', 'publication') })
      .to eq(%w[E118_IIN Q708_ISPC LEGACY_VERBATIM])
    verbatim = messages.last.dig('contents', 'en', 'content').map { |node| node.dig('content', 0, 'text') }
    expect(verbatim).to eq(['Operational Bulletin No. 597', 'P 3-4 Exampleland LIR', 'List No. 12', 'Exampleland ADD',
                            'P 7 Exampleland ADD', '| Code | Service | Remarks |', '| 12 | Telex | none |',
                            'P 9 Otherland CHG', '| Country or area | Company name and address | IIN |',
                            '| Otherland | Other Telecom | 89 98 01 |'])
  end

  it 'keeps the lines before the first section heading as verbatim amendment blocks' do
    body = <<~TEXT
      Operational Bulletin No. 597
      1.III.1995
      P 7 Exampleland ADD
      | Code | Service | Remarks |
      | 12 | Telex | none |
      GENERAL INFORMATION
      TELEPHONE SERVICE
      Some text.
      AMENDMENTS TO SERVICE PUBLICATIONS
      P 9 Exampleland ADD
      | Code | Service | Remarks |
      | 13 | Telex | none |
    TEXT
    transcribe(597, reader: reader_for(body))

    verbatim = load('amendments.yaml').fetch('messages').last
    expect(verbatim.dig('contents', 'en', 'content').map { |node| node.dig('content', 0, 'text') }).to eq(
      ['Operational Bulletin No. 597', '1.III.1995', 'P 7 Exampleland ADD', '| Code | Service | Remarks |',
       '| 12 | Telex | none |', 'P 9 Exampleland ADD', '| Code | Service | Remarks |', '| 13 | Telex | none |']
    )
    blocks = load('transcription-report.yaml').fetch('blocks')
    expect(blocks.map { |block| block.values_at('status', 'section', 'heading') }).to eq(
      [%w[verbatim preamble Operational\ Bulletin\ No.\ 597], %w[verbatim preamble P\ 7\ Exampleland\ ADD],
       %w[verbatim amendments P\ 9\ Exampleland\ ADD]]
    )
  end

  it 'does not read a trailing capitalised word in prose as an action marker' do
    body = <<~TEXT
      AMENDMENTS TO SERVICE PUBLICATIONS
      P 9 Exampleland ADD
      | Code | Service | Remarks |
      | 13 | Telex | none |
      Contact: Telecom Italia SPA
    TEXT
    transcribe(597, reader: reader_for(body))

    report = load('transcription-report.yaml')
    expect(report.fetch('unknown_markers')).to eq([])
    expect(report.dig('summary', 'unknown_markers')).to eq(0)
    expect(report.fetch('blocks').map { |block| block.values_at('heading', 'lines') })
      .to eq([['P 9 Exampleland ADD', 4]])
  end

  it 'keeps structured tables from a soffice or .docx read verbatim instead of dropping them' do
    table = Ituob::SourceDocuments::Table.new(rows: [%w[Code Service Remarks], %w[12 Telex none]].map do |cells|
      Ituob::SourceDocuments::Row.new(cells: cells)
    end)
    document = Ituob::SourceDocuments::Document.new(
      paragraphs: ['AMENDMENTS TO SERVICE PUBLICATIONS', 'P 7 Exampleland ADD'], tables: [table], conversion: :soffice
    )
    reader = Class.new { define_singleton_method(:read) { |_path| document } }
    transcribe(597, reader: reader)

    verbatim = load('amendments.yaml').fetch('messages').last
    expect(verbatim.dig('contents', 'en', 'content').map { |node| node.dig('content', 0, 'text') })
      .to eq(['P 7 Exampleland ADD', '| Code | Service | Remarks |', '| 12 | Telex | none |'])
    blocks = load('transcription-report.yaml').fetch('blocks')
    expect(blocks.map { |block| block.values_at('section', 'status', 'lines') })
      .to eq([['amendments', 'verbatim', 1], ['tables', 'verbatim', 2]])
  end

  it 'keeps prose lines inside a supported block verbatim' do
    body = <<~TEXT
      AMENDMENTS TO SERVICE PUBLICATIONS
      P 3-4 Exampleland LIR
      | Country or area | Company name and address | IIN |
      | Exampleland | Example Telecom | 89 99 01 |
      Note: this IIN replaces 89 99 00 from 1.III.1995, contact Mr Smith.
    TEXT
    transcribe(597, reader: reader_for(body))

    messages = load('amendments.yaml').fetch('messages')
    expect(messages.map { |message| message.dig('target', 'publication') }).to eq(%w[E118_IIN LEGACY_VERBATIM])
    expect(messages.last.dig('contents', 'en', 'content').map { |node| node.dig('content', 0, 'text') })
      .to eq(['P 3-4 Exampleland LIR', 'Note: this IIN replaces 89 99 00 from 1.III.1995, contact Mr Smith.'])
    blocks = load('transcription-report.yaml').fetch('blocks')
    expect(blocks.map { |block| block.values_at('status', 'lines', 'verbatim_lines') }).to eq([['supported', 4, 2]])
  end

  def amendment_publications_and_verbatim
    messages = load('amendments.yaml').fetch('messages')
    [messages.map { |message| message.dig('target', 'publication') },
     messages.last.dig('contents', 'en', 'content').map { |node| node.dig('content', 0, 'text') }]
  end

  [['an earlier action heading', 'P 3-4 Exampleland SUP', 'P 5 Exampleland LIR'],
   ['an earlier heading for another country', 'P 3-4 Exampleland LIR', 'P 5 Otherland LIR']]
    .each do |name, earlier, heading|
    it "keeps #{name} with no table of its own verbatim instead of dropping it" do
      rows = [earlier, heading, '| Country or area | Company name and address | IIN |',
              '| Exampleland | Example Telecom | 89 99 01 |']
      transcribe(597, reader: reader_for(['AMENDMENTS', *rows].join("\n")))

      expect(amendment_publications_and_verbatim).to eq([%w[E118_IIN LEGACY_VERBATIM], [earlier, heading]])
      block = load('transcription-report.yaml').fetch('blocks').first
      expect(block.values_at('status', 'heading', 'verbatim_lines')).to eq(['supported', earlier, 2])
      expect(block['reason']).to eq(prose_kept)
    end
  end

  let(:prose_kept) { 'lines the structured table does not carry (a position, other headings, notes) are kept verbatim' }

  it 'keeps the position of a fully supported table in amendments.yaml' do
    rows = ['P 3-4 Exampleland LIR', '| Country or area | Company name and address | IIN |',
            '| Exampleland | Example Telecom | 89 99 01 |']
    transcribe(597, reader: reader_for(['AMENDMENTS', *rows].join("\n")))

    expect(amendment_publications_and_verbatim).to eq([%w[E118_IIN LEGACY_VERBATIM], ['P 3-4 Exampleland LIR']])
    block = load('transcription-report.yaml').fetch('blocks').first
    expect(block.values_at('status', 'verbatim_lines', 'reason')).to eq(['supported', 1, prose_kept])
  end

  it 'reads a table under a heading without a position with nothing kept verbatim' do
    rows = ['Exampleland LIR', '| Country or area | Company name and address | IIN |',
            '| Exampleland | Example Telecom | 89 99 01 |']
    transcribe(597, reader: reader_for(['AMENDMENTS', *rows].join("\n")))

    expect(load('amendments.yaml').fetch('messages').map { |message| message.dig('target', 'publication') })
      .to eq(%w[E118_IIN])
    block = load('transcription-report.yaml').fetch('blocks').first
    expect(block.values_at('status', 'verbatim_lines', 'reason')).to eq(['supported', nil, nil])
  end

  ['* Exampleland  Footnoted Telecom  89 99 02', 'SEE:  Old Telecom  89 99 00', "#Exampleland\tHash Telecom\t89 99 03"]
    .each do |skipped|
    it "keeps a whitespace row Legacy::TableLayout skips (#{skipped.split.first}) verbatim" do
      rows = ['Exampleland LIR', 'Country or area  Company name and address  IIN',
              'Exampleland  Example Telecom  89 99 01', skipped]
      transcribe(597, reader: reader_for(['AMENDMENTS', *rows].join("\n")))

      expect(amendment_publications_and_verbatim).to eq([%w[E118_IIN LEGACY_VERBATIM], ['Exampleland LIR', skipped]])
      block = load('transcription-report.yaml').fetch('blocks').first
      expect(block.values_at('status', 'verbatim_lines', 'reason')).to eq(['supported', 1, prose_kept])
    end
  end

  [['  ', '899902'], ["\t", '899902'], ['  ', '12 34']].each do |separator, iin|
    it "keeps a block wholly verbatim when a row's IIN #{iin} (#{separator.inspect} columns) is not one the " \
       'table reader reads' do
      unread = ['Otherland', 'Other Telecom', iin].join(separator)
      rows = ['Exampleland LIR', ['Country or area', 'Company name and address', 'IIN'].join(separator),
              ['Exampleland', 'Example Telecom', '89 99 01'].join(separator), unread]
      transcribe(597, reader: reader_for(['AMENDMENTS', *rows].join("\n")))

      expect(verbatim_texts).to eq(rows)
      block = load('transcription-report.yaml').fetch('blocks').first
      expect(block.values_at('status', 'reason')).to eq(['verbatim', "table row the table reader does not read: #{unread}"])
    end
  end

  it 'keeps a List No. heading over an ISPC table verbatim' do
    rows = ['List No. 12', 'Exampleland ADD', '| ISPC | Signalling point name | Operator |',
            '| 2-100-1 | Town Centre | Example Operator |']
    transcribe(597, reader: reader_for(['AMENDMENTS', *rows].join("\n")))

    expect(amendment_publications_and_verbatim)
      .to eq([%w[Q708_ISPC LEGACY_VERBATIM], ['List No. 12', 'Exampleland ADD']])
    block = load('transcription-report.yaml').fetch('blocks').first
    expect(block.values_at('status', 'verbatim_lines')).to eq(['supported', 1])
  end

  def verbatim_texts
    messages = load('amendments.yaml').fetch('messages')
    expect(messages.map { |message| message.dig('target', 'publication') }).to eq(%w[LEGACY_VERBATIM])
    messages.last.dig('contents', 'en', 'content').map { |node| node.dig('content', 0, 'text') }
  end

  it 'keeps an E.118 table followed directly by another table wholly verbatim' do
    rows = ['P 3-4 Exampleland LIR', '| Country or area | Company name and address | IIN |',
            '| Exampleland | Example Telecom | 89 99 01 |', '| Code | Service | Remarks |', '| 12 | Telex | none |']
    transcribe(597, reader: reader_for(['AMENDMENTS TO SERVICE PUBLICATIONS', *rows].join("\n")))

    expect(verbatim_texts).to eq(rows)
    block = load('transcription-report.yaml').fetch('blocks').first
    expect(block.values_at('status', 'lines')).to eq(['verbatim', 5])
    expect(block['reason']).to start_with('table rows do not match one e118 header: | Code | Service | Remarks |')
  end

  it 'keeps an ISPC table with a header-like note row wholly verbatim' do
    rows = ['List No. 12', 'Exampleland ADD', '| ISPC | Signalling point name | Operator |',
            '| 2-100-1 | Town Centre | Example Operator |', '| Note | see list | below |']
    transcribe(597, reader: reader_for(['AMENDMENTS TO SERVICE PUBLICATIONS', *rows].join("\n")))

    expect(verbatim_texts).to eq(rows)
    blocks = load('transcription-report.yaml').fetch('blocks')
    expect(blocks.map { |block| block['status'] }).to eq(%w[verbatim])
    expect(blocks.first['reason']).to start_with('table rows do not match one ispc header: | Note | see list | below |')
  end

  it 'keeps a whitespace E.118 table followed by another whitespace table wholly verbatim' do
    rows = ['P 3-4 Exampleland LIR', 'Country or area  Company name and address  IIN',
            'Exampleland  Example Telecom  89 99 01', 'Code  Service  Number', 'Zone 1  Telex  89 12']
    transcribe(597, reader: reader_for(['AMENDMENTS TO SERVICE PUBLICATIONS', *rows].join("\n")))

    expect(verbatim_texts).to eq(rows)
    block = load('transcription-report.yaml').fetch('blocks').first
    expect(block.values_at('status', 'lines')).to eq(['verbatim', 5])
    expect(block['reason']).to eq('table rows do not match one e118 header: Code  Service  Number')
  end

  it 'keeps a pipe E.118 table with a whitespace row under it wholly verbatim' do
    rows = ['P 3-4 Exampleland LIR', '| Country or area | Company name and address | IIN |',
            '| Exampleland | Example Telecom | 89 99 01 |', 'Zone 1  Telex  89 12']
    transcribe(597, reader: reader_for(['AMENDMENTS TO SERVICE PUBLICATIONS', *rows].join("\n")))

    expect(verbatim_texts).to eq(rows)
    block = load('transcription-report.yaml').fetch('blocks').first
    expect(block.values_at('status', 'reason'))
      .to eq(['verbatim', 'table rows do not match one e118 header: Zone 1  Telex  89 12'])
  end

  it 'reads a whitespace E.118 table as structure without copying its header as prose' do
    rows = ['P 3-4 Exampleland LIR', 'Country or area  Company name and address  IIN',
            'Exampleland  Example Telecom  89 99 01']
    transcribe(597, reader: reader_for(['AMENDMENTS TO SERVICE PUBLICATIONS', *rows].join("\n")))

    expect(amendment_publications_and_verbatim).to eq([%w[E118_IIN LEGACY_VERBATIM], ['P 3-4 Exampleland LIR']])
    block = load('transcription-report.yaml').fetch('blocks').first
    expect(block.values_at('status', 'register', 'verbatim_lines')).to eq(['supported', 'e118', 1])
  end

  it 'keeps a block verbatim when a parsed entry fails the adapter key format' do
    rows = ['P 3-4 Exampleland LIR', '| Country or area | Company name and address | IIN |',
            '| Exampleland | 89 99 03 | Remarks |']
    transcribe(597, reader: reader_for(['AMENDMENTS TO SERVICE PUBLICATIONS', *rows].join("\n")))

    expect(verbatim_texts).to eq(rows)
    block = load('transcription-report.yaml').fetch('blocks').first
    expect(block.values_at('status', 'reason'))
      .to eq(['verbatim', 'rows failed adapter validation: | Exampleland | 89 99 03 | Remarks |'])
  end

  it 'reports a conversion error for one number and writes no issue directory' do
    reader = Class.new do
      define_singleton_method(:read) do |path|
        raise Ituob::SourceDocuments::AntiwordConverter::ConversionError, "antiword could not read #{path}: bad"
      end
    end

    expect { transcribe(597, reader: reader) }
      .to raise_error(Backfill::Transcription::ReadFailed, /\A№ 597: antiword could not read .*: bad\z/)
    expect(Dir.exist?(@issue_dir)).to be(false)
  end

  it 'exits non-zero with one line naming the number when the original cannot be read' do
    FileUtils.mkdir_p(File.join(@dir, 'bin'))
    File.write(File.join(@dir, 'bin', 'antiword'), "#!/bin/sh\necho 'not a Word file' >&2\nexit 1\n")
    File.chmod(0o755, File.join(@dir, 'bin', 'antiword'))
    env = { 'PATH' => "#{File.join(@dir, 'bin')}:#{ENV.fetch('PATH')}" }
    script = File.join(repo_root, 'scripts/backfill/transcribe_issue.rb')
    _out, err, status = Open3.capture3(env, RbConfig.ruby, script, '597', '--out', @data, '--refs', @refs,
                                       '--inventory', @inventory)

    expect(status.success?).to be(false)
    expect(err.lines.size).to eq(1)
    expect(err).to start_with('№ 597: ')
    expect(Dir.exist?(@issue_dir)).to be(false)
  end

  it 'builds the same patches as the legacy adapter through build_ob_issues' do
    transcribe(597, reader: reader_for(text))
    run_build

    document = Ituob::SourceDocuments::Document.new(paragraphs: supported_text.lines(chomp: true), tables: [])
    expected = Ituob::Legacy::AmendmentAdapter.changes(document, issue_number: 597)
    expect(built_files).to eq(%w[e118-iin/001-LIR.yaml e118-iin/002-LIR.yaml q708-ispc/001-ADD.yaml])
    expect(built_patches).to eq(summarize(expected))
    expect(File.read(File.join(@out, '597', 'legacy-verbatim', 'text.yaml'))).to include('| 12 | Telex | none |')
  end

  it 'refuses a class (a) corpus number before reading or writing anything' do
    reader = reader_for(text)
    expect(reader).not_to receive(:read)

    expect { transcribe(597, 669, reader: reader) }
      .to raise_error(Backfill::Transcription::Refused, /class \(a\).*669.*never re-extracted/)
    expect(Dir.exist?(@data)).to be(false)
  end

  it 'refuses an original whose sha256 differs from the refs manifest' do
    write_refs(@refs, sha256: 'a' * 64)

    expect { transcribe(597, reader: reader_for(text)) }
      .to raise_error(Backfill::Transcription::Refused, /sha256 .*the refs manifest says a{64}/)
  end

  it 'transcribes the real № 597 original into exactly the two demo patches' do
    skip 'antiword is not installed' unless Ituob::SourceDocuments::AntiwordConverter.available?
    names = %w[ob597_e118_lir.yaml ob597_ispc_add.yaml]
    unless names.all? { |name| File.file?(File.join(legacy_fixtures, name)) }
      skip 'Waiting for the № 597 demo patch fixtures (Legacy::TableLayout parser card)'
    end

    transcribe(597, reader: Ituob::SourceDocuments::DocReader)
    run_build

    demo = names.map { |name| YAML.safe_load_file(File.join(legacy_fixtures, name)) }
    expect(built_patches).to match_array(summarize(demo))
  end
end
