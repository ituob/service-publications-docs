# frozen_string_literal: true

module Ituob
  module Legacy
    # Restore merged cells in the marked columns of one finished table.
    module RowspanFiller
      def self.fill(rows, header:, columns:)
        header.each_with_index do |column, index|
          fill_column(rows, index) if columns.include?(column)
        end
      end

      def self.fill_column(rows, index)
        previous = ''
        rows.each do |row|
          previous = row[index] unless row[index].empty?
          row[index] = previous
        end
      end
      private_class_method :fill_column
    end
  end
end
