# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

RSpec.describe Ituob::SourceDocuments::AntiwordConverter do
  let(:success) { instance_double(Process::Status, success?: true) }

  it 'requests CP1252 without wrapping, decodes it and cleans the text without changing table spacing' do
    output = "Optus\x92 voice \x96 caf\xE9\n\n".b +
             "  | Country | Company | IIN |\n  | Australia | Op\xADtus | 89 61 12 |\n".b
    expect(Open3).to receive(:capture3)
      .with('antiword', '-m', 'cp1252.txt', '-w', '0', File.expand_path('issue.doc'), binmode: true)
      .and_return([output, 'mapping warning', success])

    document = described_class.read('issue.doc')

    expect(document.source_path).to eq(File.expand_path('issue.doc'))
    expect(document.conversion).to eq(:antiword)
    expect(document.tables).to eq([])
    expect(document.paragraphs).to eq([
                                        'Optus’ voice – café',
                                        '  | Country | Company | IIN |',
                                        '  | Australia | Optus | 89 61 12 |'
                                      ])
    expect(document.body_text.encoding).to eq(Encoding::UTF_8)
  end
end

RSpec.describe Ituob::SourceDocuments::AntiwordConverter do
  let(:success) { instance_double(Process::Status, success?: true) }

  it 'keeps undefined CP1252 bytes visible as replacement characters' do
    allow(Open3).to receive(:capture3).and_return(["\x81\x8D\x8F\x90\x9D".b, '', success])

    expect(described_class.read('/data/issue.doc').body_text).to eq("\uFFFD" * 5)
  end

  it 'reports the source and stderr when antiword fails' do
    failure = instance_double(Process::Status, success?: false)
    allow(Open3).to receive(:capture3).and_return(['partial text', 'Not a Word document', failure])

    expect { described_class.read('/data/issue.doc') }
      .to raise_error(described_class::ConversionError, /antiword.*issue\.doc.*Not a Word document/)
  end

  it 'raises a clear error when neither converter is installed' do
    allow(ENV).to receive(:fetch).with('PATH', '').and_return('')
    allow(Open3).to receive(:capture3).and_raise(Errno::ENOENT, 'antiword')

    expect { Ituob::SourceDocuments::DocReader.read('/data/issue.doc') }
      .to raise_error(described_class::ConversionError, /antiword is required.*install antiword/i)
    expect(Open3).to have_received(:capture3).once
  end
end

RSpec.describe Ituob::SourceDocuments::AntiwordConverter do
  let(:success) { instance_double(Process::Status, success?: true) }

  it 'leaves synthetic table lines readable by the legacy layout' do
    output = "P 3-4 Exampleland LIR\n| Country | Company name | IIN |\n| Exampleland | Telecom | 89 99 01 |\n"
    allow(Open3).to receive(:capture3).and_return([output.b, '', success])

    tables = Ituob::Legacy::TableLayout.read(described_class.read('/data/issue.doc'), issue_number: 597)

    expect(tables.size).to eq(1)
    expect(tables.first.rows).to eq([['Exampleland', 'Telecom', '89 99 01']])
  end
end

RSpec.describe Ituob::SourceDocuments::AntiwordConverter do
  describe '.available?' do
    it 'requires an executable file on PATH' do
      Dir.mktmpdir do |directory|
        allow(ENV).to receive(:fetch).with('PATH', '').and_return(directory)
        expect(described_class).not_to be_available
        executable = File.join(directory, 'antiword')
        File.write(executable, '')
        expect(described_class).not_to be_available
        File.chmod(0o755, executable)
        expect(described_class).to be_available
      end
    end
  end
end

RSpec.describe Ituob::SourceDocuments::AntiwordConverter do
  let(:fixture) { File.expand_path('../../fixtures/legacy_doc/T-SP-OB.597-1995-MSW-E.doc', __dir__) }

  it 'reads the real WinWord 2.0 № 597 fixture with its E.118 and ISPC table lines intact' do
    skip 'antiword is not installed' unless described_class.available?

    document = Ituob::SourceDocuments::DocReader.read(fixture)

    expect(document.conversion).to eq(:antiword)
    expect(document.body_text).to include('List No. 23', 'Optus Communications Pty. Ltd.', 'NMT-450 “COMLIET”')
    %w[12 21 23].each do |suffix|
      expect(document.paragraphs).to include(a_string_matching(/\|Australia\s+\|Optus.*\|89 61 #{suffix}\s+\|/))
    end
    expect(document.paragraphs).to include(a_string_matching(/\|Lithuania.*\|2-236-5\s+\|NMT-450 “COMLIET”/))
    expect(document.body_text).to include('–', 'é')
    expect(document.body_text).to be_valid_encoding
  end
end
