# frozen_string_literal: true

require 'spec_helper'
require 'ituob/legacy'

RSpec.describe Ituob::Legacy::RowspanFiller do # rubocop:disable Metrics/BlockLength
  def read_tables(text, issue_number: 567)
    document = Ituob::SourceDocuments::Document.new(paragraphs: [text], tables: [])
    Ituob::Legacy::TableLayout.read(document, issue_number: issue_number)
  end

  it 'fills a three-row country span and picks up the next country' do
    table, = read_tables(<<~TEXT)
      | Country | Company name | IIN |
      | Exampleland | First Operator | 89 99 01 |
      | | Second Operator | 89 99 02 |
      | | Third Operator | 89 99 03 |
      | Otherland | Fourth Operator | 89 98 01 |
      | | Fifth Operator | 89 98 02 |
    TEXT

    expect(table.rows.map(&:first)).to eq(%w[Exampleland Exampleland Exampleland Otherland Otherland])
  end

  it 'keeps filled country cells independent when one is edited in place' do
    table, = read_tables(<<~TEXT)
      | Country | Company name | IIN |
      | A | X | 89 99 01 |
      | | Y | 89 99 02 |
      | | Z | 89 99 03 |
    TEXT

    table.rows[1][0] << '!'

    expect(table.rows.map(&:first)).to eq(['A', 'A!', 'A'])
  end

  it 'starts a new carry at each table' do
    tables = read_tables(<<~TEXT)
      | Country | Company name | IIN |
      | Exampleland | First Operator | 89 99 01 |
      P 4 LIR
      | Country | Company name | IIN |
      | | Second Operator | 89 99 02 |
    TEXT

    expect(tables.map { |table| table.rows.first.first }).to eq(['Exampleland', ''])
  end

  it 'leaves an unmarked column blank in the 2000s profile' do
    table, = read_tables(<<~TEXT, issue_number: 707)
      | Country | Company name | IIN |
      | Exampleland | First Operator | 89 99 01 |
      | | | 89 99 02 |
    TEXT

    expect(table.rows.last).to eq(['Exampleland', '', '89 99 02'])
  end

  it 'merges a continuation line before filling the country' do
    table, = read_tables(<<~TEXT)
      | Country | Company name | IIN |
      | Exampleland | First Operator | 89 99 01 |
      | | Second Operator | 89 99 02 |
      | | Second Address | |
    TEXT

    expect(table.rows).to eq([
                               ['Exampleland', 'First Operator', '89 99 01'],
                               ['Exampleland', "Second Operator\nSecond Address", '89 99 02']
                             ])
  end
end
