# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'net/http'
require 'tempfile'
require 'time'
require 'uri'

module Backfill
  # Sequential acquisition of resolved inventory URLs, with durable checksum records.
  class Downloader
    Response = Struct.new(:status, :body, :content_type)
    class ChecksumMismatch < StandardError; end
    class NetworkDown < StandardError; end

    # HTTP adapter; tests supply a client without making network requests.
    class HttpClient
      def get(url)
        uri = URI(url)
        Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https',
                                            open_timeout: 15, read_timeout: 30) do |http|
          res = http.get(uri.request_uri, 'User-Agent' => 'ituob-backfill-downloader (service-publications-docs#149)')
          Response.new(res.code.to_i, res.body, res['content-type'])
        end
      end
    end

    def initialize(client:, staging_root:, manifest_path:, delay: 1.0, retries: 4, backoff: 2.0,
                   sleeper: ->(s) { sleep(s) }, clock: -> { Time.now.utc })
      @client = client
      @staging_root = staging_root
      @manifest_path = manifest_path
      @delay = delay
      @retries = retries
      @backoff = backoff
      @sleeper = sleeper
      @clock = clock
      @requests = @network_errors = 0
      @manifest = File.exist?(manifest_path) ? JSON.parse(File.read(manifest_path)) : {}
    end

    def acquisition_list(entries)
      verify_manifest
      entries.select do |entry|
        url = entry['source_url']
        url && !entry.dig('local_evidence', 'reference_doc') && !downloaded?(url)
      end
    end

    def download_all(entries)
      acquisition_list(entries).each do |entry|
        acquire(entry)
        save_manifest
      end
      @manifest
    end

    private

    def verify_manifest
      @manifest.each_value do |row|
        next unless row['sha256']

        path = staged_path(row.fetch('path'))
        next unless File.exist?(path)
        next if Digest::SHA256.file(path).hexdigest == row['sha256']

        raise ChecksumMismatch, "checksum mismatch: #{path}"
      end
    end

    def downloaded?(url)
      row = @manifest[url]
      row && row['sha256'] && File.file?(staged_path(row.fetch('path')))
    end

    def staged_path(relative_path)
      File.join(@staging_root, relative_path)
    end

    def relative_destination(entry)
      uri = URI(entry.fetch('source_url'))
      name = File.basename(uri.path)
      match = name.match(/\AT-SP-OB\.(\d+)-(\d{4})-[\w.-]+\.(?:docx?|pdf)\z/i)
      unless %w[http https].include?(uri.scheme) && match && match[1].to_i == entry.fetch('number')
        raise ArgumentError, "invalid resolved file URL: #{uri}"
      end

      File.join("#{match[2].to_i / 10 * 10}s", name)
    end

    def acquire(entry)
      url = entry.fetch('source_url')
      relative_path = relative_destination(entry)
      path = staged_path(relative_path)
      raise ChecksumMismatch, "existing file has no matching manifest checksum: #{path}" if File.exist?(path)

      row = entry.slice('number').merge('url' => url)
      response = fetch(url)
      if response.status != 200 || response.content_type.to_s.include?('html')
        @manifest[url] = row.merge('error' => "HTTP #{response.status}: #{response.content_type}")
        return
      end

      atomic_write(path, response.body)
      @manifest[url] = row.merge('class' => entry.fetch('class'), 'path' => relative_path,
                                 'sha256' => Digest::SHA256.file(path).hexdigest,
                                 'bytes' => File.size(path), 'fetched_at' => @clock.call.iso8601)
    rescue IOError, SystemCallError, Timeout::Error, SocketError => e
      @manifest[url] = row.merge('error' => "#{e.class}: #{e.message}")
    rescue NetworkDown => e
      @manifest[url] = row.merge('error' => e.message)
      save_manifest
      raise
    end

    def fetch(url)
      attempt = 0
      loop do
        response, error = request(url)
        return response if response && response.status != 429 && response.status < 500

        if attempt >= @retries
          raise error if error

          return response
        end
        @sleeper.call(@backoff * (2**attempt))
        attempt += 1
      end
    end

    def request(url)
      @sleeper.call(@delay) if @requests.positive?
      @requests += 1
      response = @client.get(url)
      @network_errors = 0
      [response, nil]
    rescue IOError, SystemCallError, Timeout::Error, SocketError => e
      @network_errors += 1
      raise NetworkDown, "5 consecutive network errors: #{e.class}: #{e.message}" if @network_errors >= 5

      [nil, e]
    end

    def atomic_write(path, data)
      FileUtils.mkdir_p(File.dirname(path))
      Tempfile.create(['.acquisition-', '.tmp'], File.dirname(path)) do |file|
        file.binmode
        file.write(data)
        file.close
        File.rename(file.path, path)
      end
    end

    def save_manifest
      atomic_write(@manifest_path, "#{JSON.pretty_generate(@manifest)}\n")
    end
  end
end
