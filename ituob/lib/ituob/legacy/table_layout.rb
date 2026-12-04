# frozen_string_literal: true

require 'ituob/legacy'

module Ituob
  module Legacy
    # Identify legacy tables by their printed headers and issue range.
    class TableLayout
      Profile = Struct.new(:issues, :headers, :required, :legend)
      Table = Struct.new(:register, :header, :rows, :action, :position, :country, keyword_init: true)
      ACTION = /\b(?:ADD|LIR|SUP|REP|MOD|DEL)\b/
      POSITION = /\b(?:P\s*\d+(?:\s*[-–]\s*\d+)?|List\s+No\.?\s*\d+)\b/i

      @profiles = []

      def self.register(issues, headers:, required:, legend:)
        if @profiles.any? { |profile| profile.issues.cover?(issues.begin) || issues.cover?(profile.issues.begin) }
          raise ArgumentError, "Overlapping legacy issue range: #{issues}"
        end

        @profiles << Profile.new(issues, headers, required, legend)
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
        @tables = []
        @heading = []
        @table = nil
        document.paragraphs.each { |paragraph| paragraph.each_line { |line| consume(line.strip) } }
        @tables.reject { |table| table.rows.empty? }
      end

      private

      def consume(line)
        return if ignored_line?(line)

        cells = split_cells(line)
        register, header = identify_header(cells)
        return begin_table(register, header) if register
        return record_heading(line) if heading_line?(line, cells)

        append_row(cells) if @table
      end

      def ignored_line?(line)
        line.empty? || line.start_with?('#') || line.match?(@profile.legend)
      end

      def heading_line?(line, cells)
        return false if line.start_with?('|')

        cells.size == 1 || line.match?(/\A(?:P\s*\d|List\s+No\.?\s*\d)/i)
      end

      def record_heading(line)
        @table = nil
        @heading << line
      end

      def append_row(cells)
        unless cells.size == @table.header.size
          raise ArgumentError, "Wrong number of cells for #{@table.register}: #{cells.inspect}"
        end

        @table.rows << cells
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

      def begin_table(register, header)
        action_line = @heading.reverse.find { |line| line.match?(ACTION) }.to_s
        @table = Table.new(register: register, header: header, rows: [],
                           action: action_line[ACTION], position: position,
                           country: action_line.sub(ACTION, '').sub(POSITION, '').strip)
        @tables << @table
        @heading.clear
      end

      def position
        @heading.reverse_each do |line|
          match = line[POSITION]
          return match if match
        end
        nil
      end

      Dir.glob(File.join(__dir__, 'eras', '*.rb')).sort.each do |path|
        require "ituob/legacy/eras/#{File.basename(path, '.rb')}"
      end
    end
  end
end
