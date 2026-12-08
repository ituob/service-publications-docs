# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'fileutils'
require_relative '../../../scripts/backfill/import_refs_holdings'

RSpec.describe Backfill::RefsHoldings, 'JSON Lines manifests' do
  let(:fixture) { File.expand_path('../fixtures/backfill-refs.jsonl', __dir__) }
  let(:holdings) { described_class.read(fixture) }

  it 'uses the same holdings shape as sha256sum and takes issues from the issue field' do
    legacy = described_class.read(fixture.sub('.jsonl', '.sha256')).slice(600, 669)
    expect(holdings).to eq(legacy.merge(600 => legacy[600].merge('unrelated-name.doc' => 'c' * 64)))
    expect(holdings.keys).to eq([600, 669])
    expect(holdings[600].keys).to eq(['ob-issues/600/synthetic.pdf', 'unrelated-name.doc'])
  end
end

RSpec.describe Backfill::RefsHoldings, 'invalid JSON Lines rows' do
  [
    '{', 'null', '[]',
    "{\"issue\":600,\"file\":\"a\xFF\",\"sha256\":\"#{'a' * 64}\"}",
    { issue: '600', file: 'synthetic.pdf', sha256: 'a' * 64 },
    { issue: 600.0, file: 'synthetic.pdf', sha256: 'a' * 64 },
    { file: 'synthetic.pdf', sha256: 'a' * 64 },
    { issue: 600, sha256: 'a' * 64 },
    { issue: 600, file: '', sha256: 'a' * 64 },
    { issue: 600, file: 123, sha256: 'a' * 64 },
    { issue: 600, file: 'synthetic.pdf' },
    { issue: 600, file: 'synthetic.pdf', sha256: 123 },
    { issue: 600, file: 'synthetic.pdf', sha256: 'a' * 63 },
    { issue: 600, file: 'synthetic.pdf', sha256: 'a' * 65 },
    { issue: 600, file: 'synthetic.pdf', sha256: 'g' * 64 }
  ].each do |row|
    it "reports the path and line for invalid row #{row.inspect}" do
      line = row.is_a?(Hash) ? JSON.generate(row) : row
      expect { described_class.parse(StringIO.new("\n#{line}\n"), 'issues.jsonl') }
        .to raise_error(ArgumentError, 'issues.jsonl:2: invalid manifest row')
    end
  end
end

RSpec.describe Backfill::RefsHoldings, 'committed JSON Lines manifest' do
  let(:fixture) { File.expand_path('../fixtures/backfill-refs.jsonl', __dir__) }
  let(:holdings) { described_class.read(fixture) }

  it 'imports the manifest and SHA from HEAD despite a dirty working copy' do
    Dir.mktmpdir do |refs|
      described_class.git(refs, 'init', '--quiet')
      manifest = File.join(refs, 'issues.jsonl')
      FileUtils.cp(fixture, manifest)
      described_class.git(refs, 'add', 'issues.jsonl')
      described_class.git(refs, '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                          '-c', 'commit.gpgsign=false', 'commit', '--quiet', '-m', 'Synthetic manifest')
      sha = described_class.git(refs, 'rev-parse', 'HEAD').strip
      File.write(manifest, "dirty working tree\n")
      output = File.join(refs, 'snapshot.json')

      described_class.import(refs, 'issues.jsonl', output)

      snapshot = JSON.parse(File.read(output))
      expect(snapshot).to eq('refs_commit' => sha, 'holdings' => holdings.transform_keys(&:to_s))
      expect(snapshot['holdings'].keys).to eq(%w[600 669])
    end
  end
end
