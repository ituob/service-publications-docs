# frozen_string_literal: true

require 'spec_helper'
require 'ituob/legacy'

RSpec.describe Ituob::Legacy::TableLayout do # rubocop:disable Metrics/BlockLength
  let(:document) do
    Ituob::SourceDocuments::Document.new(paragraphs: [<<~TEXT], tables: [])
      List No. 12
      Exampleland ADD
      ISPC  Name of signalling point  Operator
      | 2-100-1 | Town Centre | Example Operator |
      ISPC: International Signalling Point Code
      | 2-100-2 | Town East | Other Operator |
    TEXT
  end

  it 'recognizes the three-column ISPC header and leaves out the legend' do
    table, = described_class.read(document, issue_number: 567)

    expect(table.header).to eq(%i[ispc name operator])
    expect(table.rows).to eq([
                               ['2-100-1', 'Town Centre', 'Example Operator'],
                               ['2-100-2', 'Town East', 'Other Operator']
                             ])
    expect(table.position).to eq('List No. 12')
    expect(table.action).to eq('ADD')
  end

  it 'uses the profile through issue 706' do
    expect(described_class.read(document, issue_number: 706).size).to eq(1)
  end

  it 'rejects issues outside the registered profile' do
    [566, 707].each do |number|
      expect { described_class.read(document, issue_number: number) }
        .to raise_error(ArgumentError, "No table layout for issue #{number}")
    end
  end

  it 'reports rows with a missing separator instead of shifting their fields' do
    document.paragraphs << '| 2-100-3 | Town West |'
    expect { described_class.read(document, issue_number: 567) }
      .to raise_error(ArgumentError, /Wrong number of cells for ispc/)
  end
end
