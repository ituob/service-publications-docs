# frozen_string_literal: true

require 'json'
require 'open3'
require 'pathname'
require 'stringio'

module Backfill
  # Read OB file paths and digests from sha256sum or JSON Lines manifests.
  module RefsHoldings
    OUTPUT_PATH = 'docs/backfill/refs-holdings.json'
    ROW = %r{\A([0-9a-fA-F]{64}) [ *](?:\./)?(\S.*)\z}
    ISSUE_PATH = %r{\Aob-issues/(\d+)/.+\z}i

    module_function

    def read(path)
      File.open(path) { |io| parse(io, path) }
    end

    def parse(io, path)
      return parse_jsonl(io, path) if File.extname(path) == '.jsonl'

      rows = io.each_line.with_index(1)
      holdings = rows.each_with_object({}) do |(line, line_number), result|
        next if line.strip.empty?

        sha256, file = parse_row(line, path, line_number)
        record_file(result, file, sha256)
      end
      holdings.transform_values { |files| files.sort.to_h }
    end

    def parse_jsonl(io, path)
      holdings = io.each_line.with_index(1).each_with_object({}) do |(line, line_number), result|
        issue, file, sha256 = parse_jsonl_row(line, path, line_number)
        next unless issue

        (result[issue] ||= {})[file] = sha256
      end
      holdings.sort.to_h.transform_values { |files| files.sort.to_h }
    end

    def parse_jsonl_row(line, path, line_number)
      line = line.dup.force_encoding(Encoding::UTF_8)
      raise ArgumentError, "#{path}:#{line_number}: invalid manifest row" unless line.valid_encoding?
      return if line.strip.empty?

      row = JSON.parse(line)
      return [row['issue'], row['file'], row['sha256'].downcase] if valid_jsonl_row?(row)

      raise ArgumentError, "#{path}:#{line_number}: invalid manifest row"
    rescue JSON::ParserError
      raise ArgumentError, "#{path}:#{line_number}: invalid manifest row"
    end

    def valid_jsonl_row?(row)
      row.is_a?(Hash) && row['issue'].is_a?(Integer) &&
        row['file'].is_a?(String) && !row['file'].empty? &&
        row['sha256'].is_a?(String) && /\A[0-9a-fA-F]{64}\z/.match?(row['sha256'])
    end

    def import(root, manifest, output)
      path = relative_path(manifest)
      sha = git(root, 'rev-parse', 'HEAD').strip
      contents = git(root, 'show', "#{sha}:#{path}")
      holdings = parse(StringIO.new(contents), manifest)
      snapshot = JSON.pretty_generate('refs_commit' => sha, 'holdings' => holdings.sort.to_h)
      File.write(output, "#{snapshot}\n")
    end

    def relative_path(manifest)
      path = Pathname.new(manifest).cleanpath
      if path.absolute? || path.to_s == '..' || path.to_s.start_with?('../')
        raise ArgumentError, 'provide a manifest path relative to the refs checkout'
      end

      path
    end

    def git(root, *args)
      output, error, status = Open3.capture3('git', '-C', root, *args)
      raise ArgumentError, error.strip unless status.success?

      output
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

# Run from the docs repository, or pass a destination as the second argument.
if $PROGRAM_NAME == __FILE__
  abort "Usage: ruby #{__FILE__} MANIFEST_PATH [OUTPUT]" unless (1..2).cover?(ARGV.length)

  root = ENV.fetch('SERVICE_PUBLICATIONS_REFS_ROOT')
  Backfill::RefsHoldings.import(root, ARGV.first, ARGV[1] || Backfill::RefsHoldings::OUTPUT_PATH)
end
