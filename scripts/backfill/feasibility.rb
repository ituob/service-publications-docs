# frozen_string_literal: true

require 'yaml'
require_relative '../../ituob/lib/ituob/source_documents'
$LOAD_PATH.unshift(File.expand_path('../../ituob/lib', __dir__))

module Backfill
  # Recovery measurements, not a verdict on transcription correctness.
  # When legacy .doc files use antiword, printed tables remain in paragraph lines
  # for Legacy::TableLayout, so zero structured tables does not mean no tables.
  module Feasibility
    MARKERS = %w[ADD SUP REP LIR MOD DEL].freeze
    NON_MARKERS = %w[ITU THE].freeze
    MARKER_TOKEN = /\A((?:[A-Z]{2,4}|(?:#{MARKERS.join('|')})[A-Z]+)(?:[^A-Za-z\s.:;,(][^\s.:;,(]*)?)(?=\s|[.:;,(]|$)/
    HEADINGS = ['GENERAL INFORMATION', 'AMENDMENTS', 'AMENDMENTS TO SERVICE PUBLICATIONS',
                'SERVICE RESTRICTIONS', 'CALL-BACK', 'TELEPHONE SERVICE', 'TELEGRAM SERVICE'].freeze
    COUNTS = %w[paragraphs tables table_rows].freeze
    ENGLISH = /-E\.docx?\z/i
    NO_TEXT_SOURCE = 'no English .doc/.docx original held (PDF only)'

    module_function

    def staged_paths(directory)
      raise ArgumentError, "Not a staging directory: #{directory}" unless File.directory?(directory)

      paths = Dir.glob(File.join(directory, '**', '*')).select { |path| supported?(path) }.sort
      raise ArgumentError, "No .doc or .docx files in #{directory}" if paths.empty?

      paths
    end

    def supported?(path)
      return false if File.basename(path).start_with?('~$')

      File.file?(path) && %w[.doc .docx].include?(File.extname(path).downcase)
    end

    def selected_paths(directory, inventory, numbers)
      if numbers
        unknown = numbers - inventory.map { |entry| entry['number'] }
        raise ArgumentError, "Numbers absent from inventory: #{unknown.join(', ')}" if unknown.any?
      end
      paths = staged_paths(directory)
      return paths unless numbers

      paths = paths.select { |path| numbers.include?(issue_number(File.basename(path))) }
      missing = numbers - paths.map { |path| issue_number(File.basename(path)) }
      raise ArgumentError, "No staged .doc or .docx for inventory numbers: #{missing.join(', ')}" if missing.any?

      paths
    end

    def build(directory, inventory: [], numbers: nil)
      report(selected_paths(directory, inventory, numbers).map { |path| measure(path, inventory) })
    end

    # One English original per class b issue under refs OB-issues/; an issue with no
    # English .doc/.docx keeps a no_text_source row so the report still covers it.
    def build_class_b(directory, inventory:)
      english = staged_paths(directory).select { |path| File.basename(path).match?(ENGLISH) }
                                       .group_by { |path| issue_number(File.basename(path)) }
      files = inventory.select { |entry| entry['class'] == 'b' }.flat_map do |entry|
        paths = english[entry['number']]
        next [no_text_source(entry)] unless paths

        paths.map { |path| measure(path, inventory).merge('path' => relative(path, directory)) }
      end
      report(files)
    end

    def no_text_source(entry)
      { 'path' => nil, 'number' => entry['number'] }
        .merge(date_metadata('', entry))
        .merge('status' => 'no_text_source', 'conversion_path' => nil, 'note' => NO_TEXT_SOURCE)
    end

    def relative(path, directory)
      path.delete_prefix("#{File.expand_path(directory)}/").delete_prefix("#{directory}/")
    end

    def report(files)
      decades = files.group_by { |entry| entry['decade'] }.transform_values { |entries| summarize(entries) }
      { 'files' => files, 'decades' => decades }
    end

    def issue_number(name)
      return nil if name.match?(/\A(?:19|20)\d{2}(?:-\d{2}(?:-\d{2})?)?\.docx?\z/i)

      number = name[/\bOB[.-](\d+)/i, 1] || name[/\A(\d+)(?:\D|$)/, 1]
      number&.to_i
    end

    def date_metadata(name, entry)
      explicit = name.sub(/\bOB[.-]\d+/i, '')[/(?<!\d)((?:19|20)\d{2})(?!\d)/, 1]
      year = explicit ? explicit.to_i : entry['expected_year']
      { 'year' => year, 'year_source' => explicit ? 'filename' : entry.fetch('year_source', 'unknown'),
        'decade' => year ? "#{year / 10 * 10}s" : 'unknown' }
    end

    def metadata(path, inventory)
      name = File.basename(path)
      number = issue_number(name)
      entry = inventory.find { |row| row['number'] == number } || {}
      { 'path' => path, 'number' => number }.merge(date_metadata(name, entry))
    end

    def measure(path, inventory)
      result = metadata(path, inventory)
      reader = File.extname(path).downcase == '.doc' ? Ituob::SourceDocuments::DocReader : Ituob::SourceDocuments::DocxReader
      result.merge(measure_document(reader.read(path)))
    rescue StandardError => e
      result.merge('status' => 'error', 'conversion_path' => nil, 'error' => "#{e.class}: #{e.message}")
    end

    def marker_tokens(lines)
      lines.reject { |line| HEADINGS.include?(line.upcase) }.filter_map do |line|
        line[MARKER_TOKEN, 1]
      end.reject { |token| NON_MARKERS.include?(token) }
    end

    def text_counts(document)
      lines = document.haystack.lines.map { |line| line.split.join(' ') }
      tokens = marker_tokens(lines)
      { 'headings' => lines.map(&:upcase).select { |line| HEADINGS.include?(line) }.tally,
        'markers' => MARKERS.to_h { |marker| [marker, tokens.count(marker)] },
        'unknown_markers' => tokens.reject { |token| MARKERS.include?(token) }.tally }
    end

    def measure_document(document)
      { 'status' => 'ok', 'conversion_path' => (document.conversion || :docx).to_s,
        'paragraphs' => document.paragraphs.length, 'tables' => document.tables.length,
        'table_rows' => document.total_table_rows }.merge(text_counts(document))
    end

    def combined_hits(entries, key)
      entries.each_with_object(Hash.new(0)) do |entry, counts|
        entry.fetch(key).each { |token, count| counts[token] += count }
      end
    end

    def totals(entries)
      counts = COUNTS.to_h { |key| [key, entries.sum { |entry| entry.fetch(key) }] }
      %w[headings markers unknown_markers].each { |key| counts[key] = combined_hits(entries, key) }
      counts.merge('conversion_paths' => entries.map { |entry| entry['conversion_path'] }.tally)
    end

    def summarize(entries)
      good = entries.select { |entry| entry['status'] == 'ok' }
      no_text = entries.count { |entry| entry['status'] == 'no_text_source' }
      counts = { 'files' => entries.length, 'successful' => good.length,
                 'failed' => entries.length - good.length - no_text }
      counts['no_text_source'] = no_text if no_text.positive?
      counts.merge(totals(good))
    end
  end
end
