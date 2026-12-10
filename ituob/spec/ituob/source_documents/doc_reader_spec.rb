# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'zip'

RSpec.describe Ituob::SourceDocuments::DocReader do
  it 'prefers antiword when both converters are available' do
    allow(Ituob::SourceDocuments::AntiwordConverter).to receive(:available?).and_return(true)
    allow(Ituob::SourceDocuments::LegacyDocConverter).to receive(:available?).and_return(true)
    allow(Open3).to receive(:capture3).and_return(["Optus\x92".b, '', instance_double(Process::Status, success?: true)])
    expect(Open3).not_to receive(:capture2e)

    document = described_class.read('/data/issue.doc')

    expect(document.conversion).to eq(:antiword)
    expect(document.paragraphs).to eq(['Optus’'])
  end

  it 'retains structured Word tables through soffice when antiword is unavailable' do
    allow(ENV).to receive(:fetch).with('PATH', '').and_return('/tools')
    allow(File).to receive(:file?).and_call_original
    allow(File).to receive(:file?).with('/tools/soffice').and_return(true)
    allow(File).to receive(:executable?).with('/tools/soffice').and_return(true)
    allow(Open3).to receive(:capture2e) do |*command|
      out = command.fetch(6)
      expect(command).to eq(['soffice', "-env:UserInstallation=file://#{out}/profile", '--headless',
                             '--convert-to', 'docx', '--outdir', out, '/data/issue.doc'])
      Zip::File.open(File.join(out, 'issue.docx'), create: true) do |zip|
        zip.get_output_stream('word/document.xml') do |io|
          io.write(<<~XML)
            <w:document xmlns:w="#{Ituob::SourceDocuments::DocxReader::W_NS}">
              <w:body><w:tbl><w:tr><w:tc><w:p><w:r><w:t>Optus</w:t></w:r></w:p></w:tc></w:tr></w:tbl></w:body>
            </w:document>
          XML
        end
      end
      ['', instance_double(Process::Status, success?: true)]
    end

    document = described_class.read('/data/issue.doc')

    expect(document.conversion).to eq(:soffice)
    expect(document.source_path).to eq('/data/issue.doc')
    expect(document.tables.first.rows.map(&:cells)).to eq([['Optus']])
  end
end
