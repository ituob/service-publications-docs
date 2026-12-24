#!/usr/bin/env ruby
# frozen_string_literal: true

require 'optparse'
require_relative 'transcription'

# Usage: ruby scripts/backfill/transcribe_issue.rb NUMBER... --out DIR
#
# Reads each issue's English refs original through DocReader and writes
# DIR/issues/{NUMBER}/ (meta.yaml, amendments.yaml, general.yaml and
# transcription-report.yaml). DIR can be used as ITU_OB_DATA_ROOT for
# scripts/build_ob_issues.rb. Class (a) corpus issues are refused.
module TranscribeIssue
  ROOT = File.expand_path('../..', __dir__)

  module_function

  def options(argv)
    options = { refs: ENV.fetch('SERVICE_PUBLICATIONS_REFS_ROOT', nil),
                inventory: File.join(ROOT, 'docs/backfill/inventory.yaml') }
    parser = OptionParser.new do |opts|
      opts.banner = "Usage: ruby #{__FILE__} NUMBER... --out DIR [--refs DIR] [--inventory FILE]"
      opts.on('--out DIR', 'itu-ob-data root to write issues/{NUMBER}/ under') { |value| options[:out] = value }
      opts.on('--refs DIR', 'service-publications-refs checkout') { |value| options[:refs] = value }
      opts.on('--inventory FILE') { |value| options[:inventory] = value }
    end
    parser.parse!(argv)
    valid = options[:out] && options[:refs] && argv.any? && argv.all? { |arg| arg.match?(/\A[1-9]\d*\z/) }
    raise ArgumentError, parser.to_s unless valid

    options.merge(numbers: argv.map(&:to_i).uniq)
  end

  # What DocReader raises when an original cannot be read: antiword or
  # soffice failing, a .docx without word/document.xml, an unreadable file.
  READ_ERRORS = [
    Ituob::SourceDocuments::AntiwordConverter::ConversionError,
    Ituob::SourceDocuments::LegacyDocConverter::ConversionError,
    RuntimeError, SystemCallError, (Zip::Error if defined?(Zip::Error))
  ].compact.freeze

  # Transcribes every number it can read. Numbers whose original cannot be
  # read get no issue directory and are listed, one line each, in ReadFailed.
  def run(argv, reader: Ituob::SourceDocuments::DocReader)
    opts = options(argv)
    transcription = Backfill::Transcription
    transcription::Corpus.refuse_class_a!(opts[:numbers], transcription::Corpus.class_a(opts[:inventory]))
    sources = opts[:numbers].map { |number| transcription::Refs.source(opts[:refs], number) }
    failures = []
    directories = sources.filter_map do |source|
      document = read(reader, source, failures)
      transcription.write(opts[:out], source.number, transcription.transcribe(document, source: source)) if document
    end
    raise transcription::ReadFailed, failures.join("\n") unless failures.empty?

    directories
  end

  def read(reader, source, failures)
    reader.read(source.path)
  rescue *READ_ERRORS => e
    failures << "№ #{source.number}: #{e.message.lines.first.to_s.strip}"
    nil
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    TranscribeIssue.run(ARGV.dup).each { |directory| puts directory }
  rescue Backfill::Transcription::Refused, Backfill::Transcription::ReadFailed, ArgumentError => e
    abort e.message
  end
end
