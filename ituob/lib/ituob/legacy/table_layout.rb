# frozen_string_literal: true

require 'ituob/legacy'

module Ituob
  module Legacy
    # Identify legacy tables by their printed headers and issue range.
    class TableLayout # rubocop:disable Metrics/ClassLength
<<<<<<< HEAD
      Profile = Struct.new(:issues, :headers, :required, :legend, :multi_column)
=======
      Profile = Struct.new(:issues, :headers, :required, :legend, :spanning)
>>>>>>> origin/main
      Table = Struct.new(:register, :header, :rows, :action, :position, :country, keyword_init: true) do
        def append(cells)
          unless cells.size == header.size
            raise ArgumentError, "Wrong number of cells for #{register}: #{cells.inspect}"
          end

          key = register == :e118 ? :iin : :ispc
          cells.fetch(header.index(key)).empty? ? append_continuation(cells) : rows << cells
        end

        private

        def append_continuation(cells)
          raise ArgumentError, "Row without an identifier for #{register}: #{cells.inspect}" unless continuation?(cells)

          rows[-1] = rows.last.zip(cells).map { |parts| parts.reject(&:empty?).join("\n") }
        end

        def continuation?(cells)
          register == :e118 && rows.any? && cells.fetch(header.index(:country)).empty?
        end
      end
      ACTION = /(?:ADD|LIR|SUP|REP|MOD|DEL)/
      ACTION_SUFFIX = /(?:\A|[[:space:]])(?<action>#{ACTION})\z/
      ACTION_PREFIX = /\A(?<action>#{ACTION})(?=[[:space:]])/
      IDENTIFIERS = {
        iin: /\A89[[:space:]]+\d/,
        ispc: /\A\d-\d{3}-\d\z/
      }.freeze
      POSITION = /\b(?:P\s*\d+(?:\s*[-–]\s*\d+)?|List\s+No\.?\s*\d+)\b/i

      @profiles = []

<<<<<<< HEAD
      def self.register(issues, headers:, required:, legend:, multi_column: [])
=======
      def self.register(issues, headers:, required:, legend:, spanning: {})
>>>>>>> origin/main
        if @profiles.any? { |profile| profile.issues.cover?(issues.begin) || issues.cover?(profile.issues.begin) }
          raise ArgumentError, "Overlapping legacy issue range: #{issues}"
        end

<<<<<<< HEAD
        @profiles << Profile.new(issues, headers, required, legend, multi_column)
=======
        @profiles << Profile.new(issues, headers, required, legend, spanning)
>>>>>>> origin/main
      end

      def self.read(document, issue_number:)
        profile = @profiles.find { |candidate| candidate.issues.cover?(issue_number) }
        raise ArgumentError, "No table layout for issue #{issue_number}" unless profile

        new(profile).read(document)
      end

      def initialize(profile)
        @profile = profile
      end

      def read(document)
        unless Array(document.tables).empty?
          raise ArgumentError,
                'Structured tables are unsupported because paragraph and table heading order is unavailable'
        end

<<<<<<< HEAD
        reset_reader
        document.paragraphs.each { |paragraph| paragraph.each_line { |line| consume(line.chomp) } }
        flush_columns
        @tables.reject { |table| table.rows.empty? }
=======
        @tables = []
        @action_heading = nil
        @position = nil
        @table = nil
        document.paragraphs.each { |paragraph| paragraph.each_line { |line| consume(line.strip) } }
        finished_tables
>>>>>>> origin/main
      end

      private

<<<<<<< HEAD
      def reset_reader
        @tables = []
        @action_heading = nil
        @position = nil
        @table = nil
        @reassembler = nil
      end

      def consume(raw_line)
        line = raw_line.strip
=======
      def finished_tables
        @tables.reject { |table| table.rows.empty? }.each do |table|
          columns = @profile.spanning.fetch(table.register, [])
          RowspanFiller.fill(table.rows, header: table.header, columns: columns) unless columns.empty?
        end
      end

      def consume(line)
>>>>>>> origin/main
        return if ignored_line?(line)

        columns = repeated_e118_header(raw_line)
        return begin_table(:e118, columns.header, columns) if columns

        cells = split_cells(line)
        register, header = identify_header(cells)
        return begin_table(register, header) if register

        return consume_columns(raw_line, line, row_line?(line, cells)) if @reassembler
        return append_row(cells) if row_line?(line, cells)

        record_heading(line)
      end

      def consume_columns(raw_line, line, row)
        return if !row && record_heading(line)

        @reassembler.append(raw_line, row: row)
      end

      def repeated_e118_header(line)
        return unless @profile.multi_column.include?(:e118)

        aliases = @profile.headers.fetch(:e118)
        MultiColumnReassembler.detect(line, @profile.required.fetch(:e118), IDENTIFIERS.fetch(:iin)) do |cell|
          column_name(cell, aliases)
        end
      end

      def flush_columns
        @reassembler&.each_row { |cells| @table.append(cells) }
        @reassembler = nil
      end

      def ignored_line?(line)
        line.empty? || line.start_with?('#') || line.match?(@profile.legend)
      end

      def row_line?(line, cells)
        return true if line.start_with?('|')

        cells.size > 1 && cells.any? { |cell| IDENTIFIERS.values.any? { |pattern| pattern.match?(cell) } }
      end

      def record_heading(line)
        action = ACTION_SUFFIX.match(line) || ACTION_PREFIX.match(line)
        return unless action || line.match?(/\A#{POSITION}/)

        flush_columns
        @table = nil
        @action_heading = action if action
        @position = line[POSITION] || @position
        true
      end

      def append_row(cells)
        raise ArgumentError, "Row without a table header: #{cells.inspect}" unless @table

        @table.append(cells)
      end

      def split_cells(line)
        if line.start_with?('|') && line.end_with?('|')
          line[1...-1].split('|', -1).map(&:strip)
        else
          separator = line.include?("\t") ? "\t" : / {2,}/
          line.split(separator, -1).map(&:strip)
        end
      end

      def identify_header(cells)
        @profile.headers.each do |register, aliases|
          header = cells.map { |cell| column_name(cell, aliases) }
          next if header.include?(nil) || header.uniq != header
          next unless (@profile.required.fetch(register) - header).empty?

          return [register, header]
        end
        nil
      end

      def column_name(cell, aliases)
        label = cell.gsub(/[[:space:]]+/, ' ')
        aliases.find { |_, pattern| label.match?(pattern) }&.first
      end

      def begin_table(register, header, columns = nil)
        flush_columns
        @reassembler = columns
        action = @action_heading
        country = [action&.pre_match, action&.post_match].join.sub(POSITION, '').strip
        @table = Table.new(register: register, header: header, rows: [],
                           action: action && action[:action], position: @position, country: country)
        @tables << @table
        @action_heading = nil
      end

      Dir.glob(File.join(__dir__, 'eras', '*.rb')).sort.each do |path|
        require "ituob/legacy/eras/#{File.basename(path, '.rb')}"
      end
    end
  end
end
