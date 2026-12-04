# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'stringio'
require_relative '../../../scripts/download_backfill_sources'

RSpec.describe Backfill::Downloader do
  let(:dir) { Dir.mktmpdir }
  let(:manifest) { File.join(dir, 'manifest.json') }
  let(:staging) { File.join(dir, 'legacy') }
  let(:url) { 'https://www.itu.int/dms_pub/itu-t/opb/sp/T-SP-OB.600-1995-OAS-MSW-E.doc' }
  let(:entry) { { 'number' => 600, 'class' => 'b', 'source_url' => url } }
  let(:body) { "original\x00\xFF".b }
  let(:client) { double('client') }
  let(:sleeps) { [] }
  let(:now) { Time.utc(2026, 12, 4) }
  let(:relative_path) { File.join('1990s', File.basename(url)) }
  let(:path) { File.join(staging, relative_path) }

  def downloader(**opts)
    described_class.new(client: client, staging_root: staging, manifest_path: manifest,
                        sleeper: ->(seconds) { sleeps << seconds }, clock: -> { now }, **opts)
  end

  def response(status = 200)
    described_class::Response.new(status, body, 'application/msword')
  end

  after { FileUtils.rm_rf(dir) }

  it 'writes binary originals in decade folders and records their checksums atomically' do
    expect(client).to receive(:get).with(url).once.and_return(response)
    downloader.download_all([entry])
    expect(File.binread(path)).to eq(body)
    expect(JSON.parse(File.read(manifest)).fetch(url)).to eq(
      'number' => 600, 'class' => 'b', 'url' => url, 'path' => relative_path,
      'sha256' => Digest::SHA256.hexdigest(body), 'bytes' => body.bytesize, 'fetched_at' => now.iso8601
    )
    expect(Dir.glob(File.join(staging, '**', '*.tmp'), File::FNM_DOTMATCH)).to be_empty
    downloader.download_all([entry])
  end

  it 'fails loudly before requests when a previously downloaded file is corrupted' do
    expect(client).to receive(:get).once.and_return(response)
    downloader.download_all([entry])
    original_manifest = File.read(manifest)
    File.binwrite(path, 'corrupt')
    expect { downloader.download_all([entry]) }.to raise_error(described_class::ChecksumMismatch, /checksum mismatch/)
    expect(File.read(manifest)).to eq(original_manifest)
  end

  it 'downloads again when a recorded file is missing' do
    expect(client).to receive(:get).twice.and_return(response)
    downloader.download_all([entry])
    File.delete(path)
    downloader.download_all([entry])
    expect(File.binread(path)).to eq(body)
  end

  it 'skips matching files and detects corruption after the staging root moves' do
    expect(client).to receive(:get).with(url).once.and_return(response)
    downloader.download_all([entry])
    original_manifest = File.read(manifest)
    new_root = File.join(dir, 'relocated')
    File.rename(staging, new_root)

    downloader(staging_root: new_root).download_all([entry])
    expect(File.read(manifest)).to eq(original_manifest)

    moved_file = File.join(new_root, relative_path)
    File.binwrite(moved_file, 'corrupt')
    expect { downloader(staging_root: new_root).download_all([entry]) }
      .to raise_error(described_class::ChecksumMismatch, "checksum mismatch: #{moved_file}")
    expect(File.read(manifest)).to eq(original_manifest)
  end

  it 'records a 404 without creating a file, and retries it on the next run' do
    expect(client).to receive(:get).with(url).and_return(response(404), response)
    downloader.download_all([entry])
    expect(JSON.parse(File.read(manifest)).fetch(url)).to eq(
      'number' => 600, 'url' => url, 'error' => 'HTTP 404: application/msword'
    )
    expect(File).not_to exist(path)
    downloader.download_all([entry])
    expect(File).to exist(path)
  end

  it 'throttles retries and backs off exponentially for 429 and 5xx' do
    expect(client).to receive(:get).with(url).and_return(response(429), response(503), response)
    downloader.download_all([entry])
    expect(sleeps).to eq([2.0, 1.0, 4.0, 1.0])
  end

  it 'records retry exhaustion without leaving an original' do
    expect(client).to receive(:get).twice.and_return(response(503))
    downloader(retries: 1).download_all([entry])
    expect(JSON.parse(File.read(manifest)).fetch(url)['error']).to include('503')
    expect(File).not_to exist(path)
  end

  it 'records transport failures and stops after five consecutive errors' do
    expect(client).to receive(:get).exactly(5).times.and_raise(IOError, 'offline')
    expect { downloader.download_all([entry]) }.to raise_error(described_class::NetworkDown, /offline/)
    expect(JSON.parse(File.read(manifest)).fetch(url)['error']).to include('offline')
  end

  it 'does not accept HTML as an original' do
    expect(client).to receive(:get).and_return(described_class::Response.new(200, '<html>', 'text/html'))
    downloader.download_all([entry])
    expect(JSON.parse(File.read(manifest)).fetch(url)['error']).to include('text/html')
    expect(File).not_to exist(path)
  end

  it 'refuses to overwrite a file without a checksum record' do
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, 'existing')
    expect(client).not_to receive(:get)
    expect { downloader.download_all([entry]) }.to raise_error(described_class::ChecksumMismatch)
    expect(File.read(path)).to eq('existing')
  end

  it 'leaves no partial original or manifest when interrupted before rename' do
    expect(client).to receive(:get).and_return(response)
    allow(File).to receive(:rename).and_raise(Interrupt)
    expect { downloader.download_all([entry]) }.to raise_error(Interrupt)
    expect(File).not_to exist(path)
    expect(File).not_to exist(manifest)
    expect(Dir.glob(File.join(staging, '**', '*.tmp'), File::FNM_DOTMATCH)).to be_empty
  end

  it 'can refetch an original after interruption while saving its manifest row' do
    expect(client).to receive(:get).with(url).twice.and_return(response)
    interrupted = downloader
    allow(interrupted).to receive(:save_manifest).and_raise(Interrupt)
    expect { interrupted.download_all([entry]) }.to raise_error(Interrupt)

    expect { downloader.download_all([entry]) }.not_to raise_error
    expect(File.binread(path)).to eq(body)
    expect(JSON.parse(File.read(manifest)).fetch(url)['sha256']).to eq(Digest::SHA256.hexdigest(body))
  end

  it 'records a bad resolved URL and downloads the next entry' do
    bad_url = 'https://www.itu.int/y.pdf'
    bad_entry = entry.merge('number' => 601, 'source_url' => bad_url)
    expect(client).to receive(:get).with(url).once.and_return(response)

    downloader.download_all([bad_entry, entry])

    rows = JSON.parse(File.read(manifest))
    expect(rows.fetch(bad_url)).to eq(
      'number' => 601, 'url' => bad_url, 'error' => "invalid resolved file URL: #{bad_url}"
    )
    expect(rows.fetch(url)['sha256']).to eq(Digest::SHA256.hexdigest(body))
    expect(File.binread(path)).to eq(body)
  end

  it 'uses the staging override and persists the manifest at the repository root' do
    inventory = File.join(dir, DownloadBackfillSources::INVENTORY)
    FileUtils.mkdir_p(File.dirname(inventory))
    File.write(inventory, { 'inventory' => [entry] }.to_yaml)
    expect(client).to receive(:get).with(url).once.and_return(response)
    options = { root: dir, client: client, staging_root: staging, sleeper: ->(_) {} }
    DownloadBackfillSources.run(**options)
    DownloadBackfillSources.run(**options)
    expect(File.binread(path)).to eq(body)
    row = JSON.parse(File.read(File.join(dir, DownloadBackfillSources::MANIFEST))).fetch(url)
    expect(row['path']).to eq(relative_path)
  end

  it '--list includes distribution-only and extraction targets, excluding local and unresolved files' do
    inventory = File.join(dir, DownloadBackfillSources::INVENTORY)
    FileUtils.mkdir_p(File.dirname(inventory))
    entries = [entry, entry.merge('number' => 955, 'class' => 'a', 'source_url' => url.sub('600', '955'),
                                  'local_evidence' => { 'ob_issues_dir' => true, 'reference_doc' => false }),
               entry.merge('number' => 601, 'local_evidence' => { 'reference_doc' => true }),
               { 'number' => 1, 'class' => 'unresolved' }]
    File.write(inventory, { 'inventory' => entries }.to_yaml)
    expect_any_instance_of(Backfill::Downloader::HttpClient).not_to receive(:get)
    expect { DownloadBackfillSources.main(['--root', dir, '--list']) }
      .to output("600\tb\t#{url}\n955\ta\t#{url.sub('600', '955')}\n").to_stdout
    expect(File).not_to exist(File.join(dir, DownloadBackfillSources::MANIFEST))
  end
end
