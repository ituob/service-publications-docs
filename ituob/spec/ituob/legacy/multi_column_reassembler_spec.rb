# frozen_string_literal: true

require 'spec_helper'
require 'ituob/legacy'

RSpec.describe Ituob::Legacy::MultiColumnReassembler do # rubocop:disable Metrics/BlockLength
  def read_tables(text, issue_number)
    document = Ituob::SourceDocuments::Document.new(paragraphs: [text], tables: [])
    Ituob::Legacy::TableLayout.read(document, issue_number: issue_number)
  end

  def issuer_pairs(table)
    table.rows.map { |_, issuer, iin| [iin, issuer] }
  end

  it 'keeps a long non-space field and the offsets after it' do
    field = '!' * 100_000

    expect(described_class.header_fields("  #{field}  IIN", nil))
      .to eq([[field, 'IIN'], [2, field.length + 4]])
  end

  it 'reads two fixed-width groups down the page and preserves issuer continuations' do
    lines = [
      ['Country', 'Issuer name', 'IIN', 'Country', 'Issuer name', 'IIN'],
      ['Aland', 'Alpha Telecom', '89 99 01', 'Cland', 'Cedar Telecom', '89 99 03'],
      ['', 'North Office', '', '', 'South Office', ''],
      ['Bland', 'Birch Telecom', '89 99 02']
    ]
    text = lines.map { |cells| cells.map { |cell| cell.ljust(18) }.join.rstrip }.join("\n")

    table, = read_tables("P 3 LIR\n#{text}", 567)
    expect(issuer_pairs(table)).to eq([
                                        ['89 99 01', "Alpha Telecom\nNorth Office"],
                                        ['89 99 02', 'Birch Telecom'],
                                        ['89 99 03', "Cedar Telecom\nSouth Office"]
                                      ])
    expect([table.action, table.position]).to eq(['LIR', 'P 3'])
  end

  let(:fixed_width_header) { 'Country     Issuer name       IIN         Country     Issuer name       IIN' }
  let(:fixed_width_row) { 'Aland       Alpha Telecom     89 99 01    Cland       Cedar Telecom     89 99 03' }

  [
    ['Bland       Birch Telecom    89 99 02', 'Birch Telecom'],
    ['Bland       Birch Telecommunications  89 99 02', 'Birch Telecommunications']
  ].each do |row, issuer|
    it "preserves order when #{issuer}'s IIN starts away from the header offset" do
      text = ['P 3 LIR', fixed_width_header, fixed_width_row, row].join("\n")
      table, = read_tables(text, 567)

      expect(issuer_pairs(table)).to eq([
                                          ['89 99 01', 'Alpha Telecom'],
                                          ['89 99 02', issuer],
                                          ['89 99 03', 'Cedar Telecom']
                                        ])
    end
  end

  it 'keeps a continuation indented one space past the issuer column start' do
    continuation = "#{' ' * 13}North Office"
    text = ['P 3 LIR', fixed_width_header, fixed_width_row, continuation].join("\n")
    table, = read_tables(text, 567)

    expect(issuer_pairs(table)).to eq([
                                        ['89 99 01', "Alpha Telecom\nNorth Office"],
                                        ['89 99 03', 'Cedar Telecom']
                                      ])
  end

  [
    'Aland       Alpha Telecommunications 89 99 01    Cland       Cedar             89 99 03',
    "#{' ' * 42}Dland       Delta Telecommunications 89 99 04"
  ].each_with_index do |row, index|
    it "rejects a single-space IIN that runs across fixed fields in group #{index + 1}" do
      text = ['P 3 LIR', fixed_width_header, fixed_width_row, row].join("\n")

      expect { read_tables(text, 567) }.to raise_error(ArgumentError, /cannot place row/i)
    end
  end

  [40, 41].each do |indent|
    it "keeps a second-group record with #{indent} spaces of indentation in the second group" do
      row = "#{' ' * indent}Dland      Delta Telecom     89 99 04"
      text = ['P 3 LIR', fixed_width_header, fixed_width_row, row].join("\n")
      table, = read_tables(text, 567)

      expect(issuer_pairs(table)).to eq([
                                          ['89 99 01', 'Alpha Telecom'],
                                          ['89 99 03', 'Cedar Telecom'],
                                          ['89 99 04', 'Delta Telecom']
                                        ])
    end
  end

  [567, 707].each do |issue|
    it "fills spanned countries after flushing the last fixed-width table in issue #{issue}" do
      lines = [
        ['Country', 'Issuer name', 'IIN', 'Country', 'Issuer name', 'IIN'],
        ['Aland', 'Alpha Telecom', '89 99 01', 'Cland', 'Cedar Telecom', '89 99 03'],
        ['', 'Birch Telecom', '89 99 02', '', 'Delta Telecom', '89 99 04'],
        ['', '', '', '', 'East Office']
      ]
      text = lines.map { |cells| cells.map { |cell| cell.ljust(18) }.join.rstrip }.join("\n")

      table, = read_tables("P 3 LIR\n#{text}", issue)
      expect(table.rows).to eq([
                                 ['Aland', 'Alpha Telecom', '89 99 01'],
                                 ['Aland', 'Birch Telecom', '89 99 02'],
                                 ['Cland', 'Cedar Telecom', '89 99 03'],
                                 ['Cland', "Delta Telecom\nEast Office", '89 99 04']
                               ])
    end
  end

  it 'reads three groups in order when the middle group ends first' do
    tables = read_tables(<<~TEXT, 707)
      P 4 LIR
      | Country | Issuer name | IIN | Country | Issuer name | IIN | Country | Issuer name | IIN |
      | Aland | Alpha Telecom | 89 99 01 | Cland | Cedar Telecom | 89 99 03 | Dland | Delta Telecom | 89 99 04 |
      | Bland | Birch Telecom | 89 99 02 | | | | Eland | Elm Telecom | 89 99 05 |
      | | | | | | | | East Office | |
      List No. 12
      Otherland ADD
      ISPC  Name of signalling point  Operator
      | 2-100-1 | Town Centre | Other Operator |
    TEXT

    expect(issuer_pairs(tables.first)).to eq([
                                               ['89 99 01', 'Alpha Telecom'],
                                               ['89 99 02', 'Birch Telecom'],
                                               ['89 99 03', 'Cedar Telecom'],
                                               ['89 99 04', 'Delta Telecom'],
                                               ['89 99 05', "Elm Telecom\nEast Office"]
                                             ])
    expect(tables.last.rows).to eq([['2-100-1', 'Town Centre', 'Other Operator']])
    expect([tables.last.action, tables.last.position]).to eq(['ADD', 'List No. 12'])
  end

  it 'keeps the normal E.118 rows and continuation handling for a single group' do
    table, = read_tables(<<~TEXT, 567)
      P 3 LIR
      | Country | Issuer name | IIN |
      | Aland | Alpha Telecom | 89 99 01 |
      | | North Office | |
      | Bland | Birch Telecom | 89 99 02 |
    TEXT

    expect(table.rows).to eq([
                               ['Aland', "Alpha Telecom\nNorth Office", '89 99 01'],
                               ['Bland', 'Birch Telecom', '89 99 02']
                             ])
  end
end
