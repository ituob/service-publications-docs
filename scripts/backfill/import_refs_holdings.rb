# frozen_string_literal: true

module Backfill
  # Read OB file paths and digests from a sha256sum manifest.
  module RefsHoldings
    ROW = %r{\A([0-9a-fA-F]{64}) [ *](?:\./)?(\S.*)\z}
    ISSUE_PATH = %r{\Aob-issues/(\d+)/.+\z}i

    module_function

    def read(path)
      rows = File.foreach(path).with_index(1)
      holdings = rows.each_with_object({}) do |(line, line_number), result|
        next if line.strip.empty?

        sha256, file = parse_row(line, path, line_number)
        record_file(result, file, sha256)
      end
      holdings.transform_values { |files| files.sort.to_h }
    end

    def record_file(holdings, file, sha256)
      number = file[ISSUE_PATH, 1]
      return unless number

      (holdings[number.to_i] ||= {})[file] = sha256.downcase
    end

    def parse_row(line, path, line_number)
      match = ROW.match(line.chomp)
      raise ArgumentError, "#{path}:#{line_number}: invalid sha256 manifest row" unless match

      match.captures
    end
  end
end
