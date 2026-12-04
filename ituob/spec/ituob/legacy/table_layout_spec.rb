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

  it 'recognizes E.118 issuer and contact headers with spaces and slashes' do
    document.paragraphs = [<<~TEXT]
      P 3 Exampleland LIR
      | Country or area | Issuer name / address | IIN | Contact person and address | Date of effect |
      | Exampleland | Example Telecom | 89 99 01 | Example Office | 1.I.1998 |
    TEXT

    table, = described_class.read(document, issue_number: 567)

    expect(table.header).to eq(%i[country company iin contact effective_date])
    expect(table.rows.first).to eq(['Exampleland', 'Example Telecom', '89 99 01', 'Example Office', '1.I.1998'])
  end

  it 'uses the profile through issue 706' do
    expect(described_class.read(document, issue_number: 706).size).to eq(1)
  end

  it 'rejects issues outside the registered profile' do
    [566, 955].each do |number|
      expect { described_class.read(document, issue_number: number) }
        .to raise_error(ArgumentError, "No table layout for issue #{number}")
    end
  end

  it 'reports rows with a missing separator instead of shifting their fields' do
    document.paragraphs << '| 2-100-3 | Town West |'
    expect { described_class.read(document, issue_number: 567) }
      .to raise_error(ArgumentError, /Wrong number of cells for ispc/)
  end

  it 'reports rows after a new heading without a header' do
    document.paragraphs << "Otherland ADD\n| 2-101-1 | East Town | Otherland Telecom |"

    expect { described_class.read(document, issue_number: 567) }
      .to raise_error(ArgumentError, /Row without a table header.*2-101-1/)
  end

  it 'keeps the printed position until a new one appears' do
    document.paragraphs << <<~TEXT
      Otherland ADD
      ISPC  Name of signalling point  Operator
      | 2-101-1 | East Town | Otherland Telecom |
      List No. 13
      Thirdland ADD
      ISPC  Name of signalling point  Operator
      | 2-102-1 | West Town | Thirdland Telecom |
    TEXT

    tables = described_class.read(document, issue_number: 567)

    expect(tables.map(&:position)).to eq(['List No. 12', 'List No. 12', 'List No. 13'])
    expect(tables.map(&:country)).to eq(%w[Exampleland Otherland Thirdland])
  end
end
