#!/usr/bin/env ruby
# frozen_string_literal: true

# ruby scripts/download_backfill_sources.rb [--root DIR] [--list] [--delay SECONDS]
# BACKFILL_STAGING_ROOT overrides itu-ob-data/reference-docs/legacy under the root.
# The manifest is keyed by URL, with checksum records or recorded acquisition errors.
require 'optparse'
require 'yaml'
require_relative 'backfill/downloader'

# Command-line entry point for inventory acquisition and dry-run listing.
module DownloadBackfillSources
  INVENTORY = 'docs/backfill/inventory.yaml'
  MANIFEST = 'docs/backfill/acquisition-manifest.json'

  module_function

  def run(root:, client:, list: false, output: $stdout, staging_root: nil, **opts)
    staging_root ||= ENV['BACKFILL_STAGING_ROOT'] || File.join(root, 'itu-ob-data/reference-docs/legacy')
    downloader = Backfill::Downloader.new(client: client, staging_root: File.expand_path(staging_root),
                                          manifest_path: File.join(root, MANIFEST), **opts)
    entries = YAML.safe_load_file(File.join(root, INVENTORY)).fetch('inventory')
    return downloader.download_all(entries) unless list

    downloader.acquisition_list(entries).each do |entry|
      output.puts "#{entry.fetch('number')}\t#{entry.fetch('class')}\t#{entry.fetch('source_url')}"
    end
  end

  def main(argv)
    options = { root: File.expand_path('..', __dir__) }
    OptionParser.new do |parser|
      parser.on('--root DIR') { |value| options[:root] = File.expand_path(value) }
      parser.on('--list') { options[:list] = true }
      parser.on('--delay SECONDS', Float) { |value| options[:delay] = value }
    end.parse!(argv)
    run(client: Backfill::Downloader::HttpClient.new, **options)
  end
end

DownloadBackfillSources.main(ARGV) if $PROGRAM_NAME == __FILE__
