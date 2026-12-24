# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'set'
require 'yaml'
$LOAD_PATH.unshift(File.expand_path('../../ituob/lib', __dir__))
require 'ituob'
require 'ituob/legacy'
require 'ituob/legacy/table_layout' # registers the era ranges in Legacy::Eras

module Backfill
  # Phase C (spd#149): turn one refs original into an itu-ob-data issue
  # directory (meta.yaml, amendments.yaml, general.yaml) plus a report.
  module Transcription
    class Refused < StandardError; end
    # One line per number whose original could not be read.
    class ReadFailed < StandardError; end

    REPORT_NAME = 'transcription-report.yaml'

    # The refs original for one issue, with its provenance.
    Source = Struct.new(:number, :year, :url, :path, :file, :sha256, :refs_commit, keyword_init: true)

    # Find the English original in a service-publications-refs checkout.
    module Refs
      ENGLISH = /-E\.docx?\z/i

      module_function

      def source(root, number)
        entry = index(root).fetch(number.to_s) { raise Refused, "№ #{number} is not in the refs index.json" }
        row = english_row(root, number)
        path = locate(root, row.fetch('file'))
        verify_digest(path, row.fetch('sha256'))
        Source.new(number: number, year: entry['year'], url: row['url'] || entry['url'], path: path,
                   file: row.fetch('file'), sha256: row.fetch('sha256').downcase, refs_commit: commit(root))
      end

      def index(root)
        JSON.parse(File.read(File.join(root, 'OB-issues', 'index.json')))
      end

      def english_row(root, number)
        rows = File.foreach(File.join(root, 'OB-issues', 'manifest.jsonl')).filter_map do |line|
          JSON.parse(line) unless line.strip.empty?
        end
        rows.find { |row| row['issue'] == number && row['file'].to_s.match?(ENGLISH) } ||
          raise(Refused, "№ #{number} has no English .doc or .docx original in the refs manifest")
      end

      def locate(root, file)
        folder = file[/\AT-SP-OB\.\d+-\d{4}/]
        direct = File.join(root, 'OB-issues', folder.to_s, file)
        return direct if folder && File.file?(direct)

        Dir.glob(File.join(root, 'OB-issues', '**', file)).first ||
          raise(Refused, "#{file} is in the refs manifest but not in the refs checkout")
      end

      def verify_digest(path, expected)
        actual = Digest::SHA256.file(path).hexdigest
        return if actual.casecmp?(expected)

        raise Refused, "#{path} has sha256 #{actual}, the refs manifest says #{expected}"
      end

      def commit(root)
        output, _error, status = Open3.capture3('git', '-C', root, 'rev-parse', 'HEAD')
        status.success? ? output.strip : nil
      rescue SystemCallError
        nil
      end
    end

    # Class (a) numbers are the corpus issues; they are never re-extracted.
    module Corpus
      module_function

      def class_a(inventory_path)
        YAML.safe_load_file(inventory_path).fetch('inventory')
            .select { |row| row['class'] == 'a' }.to_set { |row| row['number'] }
      end

      def refuse_class_a!(numbers, class_a)
        corpus = numbers.select { |number| class_a.include?(number) }
        return if corpus.empty?

        raise Refused, "Refusing class (a) corpus issues #{corpus.join(', ')}: they are never re-extracted"
      end
    end

    # ProseMirror nodes for verbatim text.
    module Prose
      module_function

      def doc(content)
        { 'type' => 'doc', 'content' => content }
      end

      def paragraph(text)
        { 'type' => 'paragraph', 'content' => [{ 'type' => 'text', 'text' => text }] }
      end

      def paragraphs(lines)
        lines.map(&:strip).reject(&:empty?).map { |line| paragraph(line) }
      end
    end

    # Exposes the adapter's ProseMirror, which the model parsers (and so
    # build_ob_issues) already accept, instead of copying it here.
    class TableContent < Ituob::Legacy::AmendmentAdapter
      public :prosemirror

      def content
        prosemirror(@table.register == :e118 ? E118_COLUMNS : ISPC_COLUMNS).fetch('content')
      end
    end

    # Splits the document into its GENERAL INFORMATION and AMENDMENTS sections.
    module Sections
      GENERAL = ['GENERAL INFORMATION'].freeze
      AMENDMENTS = ['AMENDMENTS', 'AMENDMENTS TO SERVICE PUBLICATIONS'].freeze

      module_function

      # Without either heading the whole text is read as amendments. Lines
      # before the first heading (masthead, date, a stray table) are the
      # :preamble, which is read like amendments so nothing is dropped.
      def split(lines)
        sections = { preamble: [], general: [], amendments: [] }
        current = headings?(lines) ? :preamble : :amendments
        lines.each do |line|
          heading = section_for(line)
          next current = heading if heading

          sections[current] << line
        end
        sections
      end

      def headings?(lines)
        lines.any? { |line| section_for(line) }
      end

      def section_for(line)
        label = line.split.join(' ').upcase
        return :general if GENERAL.include?(label)

        :amendments if AMENDMENTS.include?(label)
      end
    end

    # GENERAL INFORMATION subsections as freeform `custom` messages.
    module General
      module_function

      def messages(lines)
        groups = lines.slice_before { |line| subheading?(line) }.to_a
        groups.filter_map do |group|
          title = subheading?(group.first) ? group.shift.strip : 'General information'
          content = Prose.paragraphs(group)
          next if content.empty? && title == 'General information'

          { 'type' => 'custom', 'title' => { 'en' => title }, 'contents' => { 'en' => Prose.doc(content) } }
        end
      end

      def subheading?(line)
        text = line.strip
        !text.start_with?('|') && text.length <= 80 && text.match?(/[A-Z]{3}/) && text == text.upcase
      end
    end

    # Action markers in amendment headings that the era catalogue does not know.
    module Markers
      TRAILING = /(?:\A|[[:space:]])(?<token>[A-Z]{3})\z/
      NON_MARKERS = %w[ITU THE].freeze

      module_function

      def era(number)
        eras = Ituob::Legacy::Eras
        return :nineties if eras::NINETIES.cover?(number)

        :noughties if eras::NOUGHTIES.cover?(number)
      end

      # Unknown markers that head a printed table, by line index. A trailing
      # capitalised word with no table under it is prose (a company suffix
      # such as "SPA"), not an action marker.
      def headings(lines, number)
        lines.each_index.filter_map do |index|
          next unless table_follows?(lines, index)

          finding = unknown(lines[index], number)
          [index, finding] if finding
        end.to_h
      end

      def table_follows?(lines, index)
        following = lines[(index + 1)..].find { |line| !line.strip.empty? }
        following.to_s.strip.start_with?('|')
      end

      def unknown(line, number)
        token = candidate(line)
        return unless token

        era = era(number)
        return uncatalogued(token, number) if era.nil?

        result = Ituob::Legacy::ActionMarkers.resolve(token, issue_number: number, era: era)
        return unless result.is_a?(Ituob::Legacy::ActionMarkers::Finding)

        result.to_h.transform_keys(&:to_s).merge('era' => era.to_s)
      end

      def candidate(line)
        text = line.strip
        return if text.start_with?('|')

        token = text[TRAILING, :token]
        token unless NON_MARKERS.include?(token)
      end

      def uncatalogued(token, number)
        { 'raw_marker' => token, 'issue_number' => number,
          'reason' => 'no legacy marker catalogue covers this issue' }
      end
    end

    # One amendment block: its heading lines and the printed lines under them.
    module Blocks
      module_function

      def split(lines, number)
        markers = Markers.headings(lines, number)
        blocks = []
        previous_heading = false
        lines.each_with_index do |line, index|
          heading = markers.key?(index) || heading?(line)
          blocks << [] if blocks.empty? || (heading && !previous_heading)
          blocks.last << line
          previous_heading = heading
        end
        blocks
      end

      def heading?(line)
        text = line.strip
        return false if text.start_with?('|')

        layout = Ituob::Legacy::TableLayout
        text.match?(layout::ACTION_SUFFIX) || text.match?(layout::ACTION_PREFIX) ||
          text.match?(/\A#{layout::POSITION}/)
      end
    end

    # The one test for whether a block may become structured output. A block
    # that fails any check goes word for word into LEGACY_VERBATIM; part of a
    # block is never emitted as structure.
    module Gate
      # These key-field formats are the gate for structured output: every
      # entry the adapter parses must match its register's format.
      E118_KEY = { field: 'issue_id_number', format: /\A\d{2}(?:\s?\d{2,})+\z/ }.freeze
      # The ISPC zone-area-point form Legacy::TableLayout::IDENTIFIERS[:ispc]
      # already uses to recognise Q.708 rows.
      ISPC_KEY = { field: 'ipsc', format: /\A\d-\d{3}-\d\z/ }.freeze
      KEYS = { e118: E118_KEY, ispc: ISPC_KEY }.freeze
      COLUMNS = { e118: Ituob::Legacy::AmendmentAdapter::E118_COLUMNS,
                  ispc: Ituob::Legacy::AmendmentAdapter::ISPC_COLUMNS }.freeze

      module_function

      # A line of the block read as a table row, in the syntax it was printed in.
      Row = Struct.new(:line, :syntax, :cells)

      # Every table row must be accounted for: exactly one header-like row (no
      # cell in the key format), first among the rows, whose columns are the
      # adapter's, and every row as wide as it and in its syntax (pipe or
      # whitespace columns). TableLayout mapped that header through the era
      # aliases, which compare case-insensitively with whitespace squeezed,
      # into table.header. TableLayout appends a whitespace data row only when
      # a cell holds one of its identifiers, so a row whose key is in the
      # gate's format but not the reader's ('899902', '12 34') would be in
      # neither the table nor the verbatim prose: it fails the gate.
      def rows_problem(block, table, number)
        rows = table_rows(block, table, number)
        return if rows.empty?

        format = KEYS.fetch(table.register).fetch(:format)
        headers = rows.select { |row| row.cells.none? { |cell| format.match?(cell) } }
        header = headers.first
        return "table rows do not match one #{table.register} header: none" unless header

        bad = headers[1] || rows.find { |row| row.cells.size != header.cells.size || row.syntax != header.syntax }
        bad ||= header unless header.equal?(rows.first) && adapter_columns?(table, header.cells)
        return "table rows do not match one #{table.register} header: #{bad.line}" if bad

        unread = rows.find { |row| !row.equal?(header) && row.syntax == :whitespace && !identifier?(row.cells) }
        "table row the table reader does not read: #{unread.line}" if unread
      end

      # The lines Legacy::TableLayout can read as table rows: pipe rows, and
      # tab- or two-space-separated lines that hold an identifier (it appends
      # those as rows) or are as wide as the table header (a header or row of
      # another table, which it skips). Headings are not rows, nor are the
      # legend and comment lines it skips (a '*' footnote row, 'SEE:' label or
      # '#' line), so those stay prose and are kept verbatim.
      def table_rows(block, table, number)
        block.map(&:strip).filter_map do |line|
          next if Blocks.heading?(line) || Ituob::Legacy::TableLayout.ignored_line?(line, issue_number: number)
          next Row.new(line, :pipe, cells(line)) if line.start_with?('|')

          columns = line.split(line.include?("\t") ? "\t" : / {2,}/).map(&:strip)
          Row.new(line, :whitespace, columns) if columns.size > 1 &&
                                                 (identifier?(columns) || columns.size >= table.header.size)
        end
      end

      def identifier?(columns)
        identifiers = Ituob::Legacy::TableLayout::IDENTIFIERS.values
        columns.any? { |cell| identifiers.any? { |identifier| identifier.match?(cell) } }
      end

      def adapter_columns?(table, header_cells)
        labels = header_cells.map { |cell| cell.downcase.split.join(' ') }
        columns = COLUMNS.fetch(table.register)
        table.header.size == labels.size && labels.uniq == labels && (table.header - columns).empty?
      end

      # The first parsed entry whose key field is not in the adapter's format,
      # shown as its printed row.
      def entries_problem(table, entries)
        key = KEYS.fetch(table.register)
        entry = entries.find { |candidate| !key.fetch(:format).match?(candidate[key.fetch(:field)].to_s.strip) }
        return unless entry

        value = entry[key.fetch(:field)].to_s.strip
        row = table.rows.find { |cells| cells.map(&:strip).include?(value) }
        "rows failed adapter validation: #{row ? "| #{row.join(' | ')} |" : "#{key.fetch(:field)} #{value.inspect}"}"
      end

      def cells(row)
        row.delete_prefix('|').delete_suffix('|').split('|', -1).map(&:strip)
      end
    end

    # Reads each amendment block through Legacy::TableLayout. Blocks that
    # pass the Gate become structured messages; everything else is verbatim.
    class Amendments
      PUBLICATIONS = { e118: 'E118_IIN', ispc: 'Q708_ISPC' }.freeze
      VERBATIM_PUBLICATION = 'LEGACY_VERBATIM'
      UNSUPPORTED_TABLE = /Row without a table header/

      attr_reader :report, :unknown_markers

      DETACHED_TABLE = 'structured table read apart from the text; its place among the amendments is unknown'
      PROSE_KEPT = 'lines the structured table does not carry (a position, other headings, notes) are kept verbatim'

      # sections: section name => lines, read in order (preamble, amendments).
      # tables: the reader's structured tables (soffice, .docx). Their order
      # against the paragraphs is lost, so each is kept verbatim on its own.
      def initialize(sections, number, tables: [])
        @number = number
        @structured = Hash.new { |hash, key| hash[key] = [] }
        @verbatim = []
        @report = []
        @unknown_markers = []
        sections.each do |name, lines|
          @section = name.to_s
          @unknown_markers.concat(Markers.headings(lines, number).values)
          Blocks.split(lines, number).each { |block| read(block) }
        end
        @section = 'tables'
        tables.each { |table| keep(table_lines(table), 'verbatim', nil, DETACHED_TABLE) }
      end

      def messages
        structured = @structured.map { |publication, content| message(publication, content) }
        verbatim = @verbatim.empty? ? [] : [message(VERBATIM_PUBLICATION, @verbatim)]
        structured + verbatim
      end

      private

      def read(block)
        tables = layout(block)
        return keep(block, 'verbatim', nil, 'no table an adapter supports') if tables.empty?

        problem = tables.lazy.filter_map { |table| Gate.rows_problem(block, table, @number) }.first
        return keep(block, 'verbatim', nil, problem) if problem

        parsed = tables.zip(tables.map { |table| structured_content(table) })
        problem = parsed.lazy.filter_map { |table, (_, entries)| Gate.entries_problem(table, entries) }.first
        return keep(block, 'verbatim', nil, problem) if problem

        parsed.each { |table, (content, _)| @structured[PUBLICATIONS.fetch(table.register)].concat(content) }
        supported(block, tables)
      rescue ArgumentError => e
        keep(block, e.message.match?(UNSUPPORTED_TABLE) ? 'verbatim' : 'failed', nil, e.message)
      rescue StandardError => e
        keep(block, 'failed', nil, "#{e.class}: #{e.message}")
      end

      def layout(block)
        document = Ituob::SourceDocuments::Document.new(paragraphs: block, tables: [])
        Ituob::Legacy::TableLayout.read(document, issue_number: @number)
      end

      # #change raises when the model parser gets no entries, so only
      # tables the adapter can turn into patches are kept as structure.
      # Returns the ProseMirror content and the parsed entries for the Gate.
      def structured_content(table)
        adapter = TableContent.new(table, @number)
        entries = adapter.change.dig('data', 'entries')
        [adapter.content, entries]
      end

      # Legacy::TableLayout skips lines that are neither a table row nor a
      # heading, so a note printed under a table is kept verbatim, after the
      # block headings for context. The table rows are the ones the Gate checked.
      # Of consecutive headings TableLayout keeps only the last action heading
      # (as the table's country and action), so every other heading line, such
      # as an earlier SUP or a List No. line, is kept verbatim too, and so is
      # the table's own heading when it holds a position.
      def supported(block, tables)
        register = tables.map { |table| table.register.to_s }.uniq.join(',')
        rows = tables.flat_map { |table| Gate.table_rows(block, table, @number).map(&:line) }
        headings = block.select { |line| Blocks.heading?(line) }
        lost = headings.dup.tap { |lines| lines.delete_at(table_heading(headings, tables) || lines.size) }
        prose = block.reject { |line| line.strip.empty? || Blocks.heading?(line) || rows.include?(line.strip) }
        return record(block, 'supported', register, nil) if lost.empty? && prose.empty?

        @verbatim.concat(Prose.paragraphs([*headings, *prose]))
        record(block, 'supported', register, PROSE_KEPT, verbatim_lines: lost.size + prose.size)
      end

      # The index of the heading line TableLayout read as the table's action
      # heading, when the structured content carries all of it. The content
      # holds only the country and action, so a heading with a position
      # ('P 3-4', 'List No. 12') is not carried and is kept verbatim.
      def table_heading(headings, tables)
        return unless tables.any?(&:action)

        layout = Ituob::Legacy::TableLayout
        index = headings.rindex do |line|
          line.strip.match?(layout::ACTION_SUFFIX) || line.strip.match?(layout::ACTION_PREFIX)
        end
        index unless index && headings[index].match?(layout::POSITION)
      end

      def table_lines(table)
        table.rows.map { |row| "| #{row.cells.map { |cell| cell.to_s.split.join(' ') }.join(' | ')} |" }
      end

      def keep(block, status, register, reason)
        @verbatim.concat(Prose.paragraphs(block))
        record(block, status, register, reason)
      end

      def record(block, status, register, reason, verbatim_lines: nil)
        @report << { 'status' => status, 'register' => register, 'section' => @section, 'heading' => block.first.strip,
                     'lines' => block.size, 'verbatim_lines' => verbatim_lines, 'reason' => reason }.compact
      end

      def message(publication, content)
        { 'type' => 'amendment', 'target' => { 'publication' => publication },
          'contents' => { 'en' => Prose.doc(content) } }
      end
    end

    module_function

    # Returns the four documents written for one issue.
    def transcribe(document, source:, conversion: document.conversion)
      lines = document.paragraphs.flat_map { |paragraph| paragraph.to_s.lines(chomp: true) }
      sections = Sections.split(lines)
      amendments = Amendments.new(sections.slice(:preamble, :amendments), source.number,
                                  tables: Array(document.tables))
      {
        'meta.yaml' => meta(source),
        'amendments.yaml' => { 'messages' => amendments.messages },
        'general.yaml' => { 'messages' => General.messages(sections[:general]) },
        REPORT_NAME => report(source, conversion, amendments.report, amendments.unknown_markers)
      }
    end

    def meta(source)
      # index.json gives the year only, so no publication_date is invented.
      { 'id' => source.number, 'publication_year' => source.year, 'languages' => { 'en' => true } }.compact
    end

    def report(source, conversion, blocks, markers)
      summary = %w[supported verbatim failed].to_h { |status| [status, blocks.count { |b| b['status'] == status }] }
      {
        'issue' => source.number,
        'source' => { 'file' => source.file, 'sha256' => source.sha256, 'url' => source.url,
                      'refs_commit' => source.refs_commit, 'conversion' => conversion&.to_s }.compact,
        'summary' => summary.merge('unknown_markers' => markers.size),
        'blocks' => blocks,
        'unknown_markers' => markers
      }
    end

    # Writes into a scratch directory and renames it into place, so a failed
    # write never leaves a partial issue directory.
    def write(root, number, files)
      directory = File.join(root, 'issues', number.to_s)
      scratch = "#{directory}.partial-#{Process.pid}"
      FileUtils.mkdir_p(scratch)
      files.each { |name, data| File.write(File.join(scratch, name), YAML.dump(data).sub(/\A---\n/, '')) }
      FileUtils.rm_rf(directory)
      File.rename(scratch, directory)
      directory
    ensure
      FileUtils.rm_rf(scratch) if scratch
    end
  end
end
