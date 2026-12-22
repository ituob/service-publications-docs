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

  def run(argv, reader: Ituob::SourceDocuments::DocReader)
    opts = options(argv)
    transcription = Backfill::Transcription
    transcription::Corpus.refuse_class_a!(opts[:numbers], transcription::Corpus.class_a(opts[:inventory]))
    sources = opts[:numbers].map { |number| transcription::Refs.source(opts[:refs], number) }
    sources.map do |source|
      files = transcription.transcribe(reader.read(source.path), source: source)
      transcription.write(opts[:out], source.number, files)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    TranscribeIssue.run(ARGV.dup).each { |directory| puts directory }
  rescue Backfill::Transcription::Refused, ArgumentError => e
    abort e.message
  end
end
