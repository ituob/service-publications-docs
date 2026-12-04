# frozen_string_literal: true

module Ituob
  module Legacy
    # Buffer the physical rows of a repeated E.118 header by printed column group.
    class MultiColumnReassembler # rubocop:disable Metrics/ClassLength
      GROUP_START_TOLERANCE = 2

      attr_reader :header

      def self.detect(line, required, identifier)
        separator = separator_for(line)
        fields, starts = header_fields(line, separator)
        names = fields.map { |field| yield field.strip }
        header = repeated_header(names, required)
        return unless header

        new(header, names.size / header.size, separator, starts, identifier)
      end

      def self.separator_for(line)
        stripped = line.strip
        return '|' if stripped.start_with?('|') && stripped.end_with?('|')

        "\t" if line.include?("\t")
      end

      def self.repeated_header(names, required)
        repeat = names.drop(1).index(names.first)
        return unless repeat

        header = names.take(repeat + 1)
        return unless (required - header).empty? && !header.include?(nil) && header.uniq == header

        header if names.each_slice(header.size).all? { |group| group == header }
      end

      def self.header_fields(line, separator)
        return [delimited_fields(line, separator), []] if separator

        fields = []
        starts = []
        # Consume each field without backtracking across a long non-space run.
        line.rstrip.scan(/\S(?:[^ \n]| (?! ))*+/) do |field|
          fields << field
          starts << Regexp.last_match.begin(0)
        end
        [fields, starts]
      end

      def self.delimited_fields(line, separator)
        return line.split(separator, -1) unless separator == '|'

        line.strip[1...-1].split(separator, -1)
      end

      def initialize(header, group_count, separator, starts, identifier)
        @header = header
        @groups = Array.new(group_count) { [] }
        @separator = separator
        @starts = starts
        @group_starts = starts.each_slice(header.size).map(&:first)
        @identifier = identifier
      end

      def append(line, row:)
        cells = row_fields(line)
        return unless cells || row
        raise ArgumentError, "Cannot place row in multi-column e118: #{line.inspect}" unless cells

        cells.each_slice(header.size).with_index { |group, index| append_group(group, index) }
      end

      def each_row(&block)
        @groups.each { |group| group.each(&block) }
      end

      private

      def append_group(group, index)
        return if group.all?(&:empty?)

        rows = @groups.fetch(index)
        if rows.empty? && group.fetch(iin_index).empty?
          raise ArgumentError, "Row without an identifier for e118: #{group.inspect}"
        end

        rows << group
      end

      def row_fields(line)
        return spaced_records(line) || fixed_fields(line) unless @separator
        return unless delimited_row?(line)

        fields = self.class.delimited_fields(line, @separator).map(&:strip)
        return fields if valid_width?(fields.size)

        raise ArgumentError, "Wrong number of cells for multi-column e118: #{fields.inspect}"
      end

      def valid_width?(size)
        size <= @groups.size * header.size && (size % header.size).zero?
      end

      def delimited_row?(line)
        return line.strip.start_with?('|') && line.strip.end_with?('|') if @separator == '|'

        line.include?(@separator) && (line.start_with?(@separator) || line.split(@separator).any? do |cell|
          @identifier.match?(cell.strip)
        end)
      end

      # A complete record can shift within its group or extend past its last
      # column. Use the first field's position to place it and the gaps to split it.
      def spaced_records(line)
        fields, offsets = self.class.header_fields(line, nil)
        records = fields.each_slice(header.size).to_a
        return unless records.all? { |record| complete_record?(record) }

        place_records(records, offsets.each_slice(header.size).map(&:first))
      end

      def place_records(records, offsets)
        slots = offsets.map { |offset| group_index(offset) }
        return unless slots.uniq == slots

        groups = Array.new(@groups.size) { Array.new(header.size, '') }
        slots.zip(records).each { |slot, record| groups[slot] = record }
        groups.flatten
      end

      def complete_record?(record)
        record.size == header.size && @identifier.match?(record.fetch(iin_index))
      end

      def group_index(offset)
        @group_starts.rindex { |start| start <= offset + GROUP_START_TOLERANCE } || 0
      end

      def fixed_fields(line)
        fields = @starts.zip(@starts.drop(1)).map do |start, finish|
          line[start...finish].to_s.strip
        end
        return validate_fixed_record(line, fields) if line.match?(/\b89[[:space:]]+\d/)

        fields if fixed_continuation?(line, fields)
      end

      def validate_fixed_record(line, fields)
        identifiers = fields.each_slice(header.size).map { |group| group.fetch(iin_index) }.reject(&:empty?)
        if identifiers.empty? || identifiers.any? { |iin| !@identifier.match?(iin) }
          raise ArgumentError, "Cannot place row in multi-column e118: #{line.inspect}"
        end

        fields
      end

      def fixed_continuation?(line, fields)
        offset = line.index(/\S/)
        return false unless offset && offset > @starts.first

        country_index = header.index(:country)
        fields.each_slice(header.size).all? do |group|
          group.fetch(iin_index).empty? && group.fetch(country_index).empty?
        end
      end

      def iin_index
        header.index(:iin)
      end
    end
  end
end
