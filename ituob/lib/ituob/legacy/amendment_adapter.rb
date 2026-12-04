# frozen_string_literal: true

require 'ituob'
require 'ituob/legacy'

module Ituob
  module Legacy
    # Reuse the model parsers for entries, then emit one patch per printed table.
    class AmendmentAdapter
      E118_COLUMNS = %i[country company iin contact effective_date].freeze
      ISPC_COLUMNS = %i[ispc dec name operator].freeze

      def self.changes(document, issue_number:)
        TableLayout.read(document, issue_number: issue_number).map do |table|
          new(table, issue_number).change
        end
      end

      def initialize(table, issue_number)
        @table = table
        @issue_number = issue_number
      end

      def change
        raise ArgumentError, "Missing action for #{@table.register} table" unless @table.action

        model, columns, register, recommendation, key = configuration
        parsed = model.parse(prosemirror(columns))
        entries = parsed.actions.flat_map(&:entries).map(&:to_hash)
        raise ArgumentError, "No entries parsed for #{register}" if entries.empty?

        patch(register, recommendation, parsed, entries, key)
      end

      private

      def patch(register, recommendation, parsed, entries, key)
        {
          'type' => parsed.actions.first.action_type,
          'register' => register,
          'recommendation' => recommendation,
          'ob_issue_no' => @issue_number.to_s,
          'identifier' => { 'code' => entries.first.fetch(key) },
          'data' => patch_data(parsed, entries),
          'reference' => "OB-#{@issue_number}"
        }
      end

      def patch_data(parsed, entries)
        entries.each { |entry| entry.delete('dec') } unless @table.header.include?(:dec)
        { '_class' => parsed.class.name.split('::').last, 'position' => @table.position, 'entries' => entries }.compact
      end

      def configuration
        if @table.register == :e118
          [Models::E118Amendment, E118_COLUMNS, 'E118_IIN', 'E.118', 'issue_id_number']
        else
          [Models::Q708ISPCAmendment, ISPC_COLUMNS, 'Q708_ISPC', 'Q.708', 'ipsc']
        end
      end

      def prosemirror(columns)
        # E.118 needs the preceding paragraph. The ISPC parser accepts a
        # country/action in a table row and expects the DEC slot before the name.
        rows = @table.rows.map { |cells| @table.header.zip(cells).to_h.values_at(*columns) }
        content = @table.register == :e118 ? e118_content(rows) : [table_node([[heading(@table.country)], *rows])]
        { 'type' => 'doc', 'content' => content }
      end

      def e118_content(rows)
        country = @table.country.empty? ? rows.first.first : @table.country
        [paragraph(heading(country)), table_node(rows.map { |row| row.reverse.drop_while(&:nil?).reverse })]
      end

      def heading(country)
        [country, @table.action].reject(&:empty?).join(' ')
      end

      def paragraph(text)
        { 'type' => 'paragraph', 'content' => [{ 'type' => 'text', 'text' => text.to_s }] }
      end

      def table_node(rows)
        { 'type' => 'table', 'content' => rows.map do |row|
          { 'type' => 'table_row', 'content' => row.map do |cell|
            { 'type' => 'table_cell', 'attrs' => { 'rowspan' => 1 }, 'content' => [paragraph(cell)] }
          end }
        end }
      end
    end
  end
end
