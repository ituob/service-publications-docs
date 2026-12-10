# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Legacy Word conversion evidence' do
  let(:report) { File.read(File.expand_path('../../../docs/backfill/conversion.adoc', __dir__)) }

  it 'records the LibreOffice version and a completed comparison for both original issues' do
    aggregate_failures do
      expect(report).to match(/LibreOffice \d+\.\d+\.\d+/)
      [597, 718].each do |issue|
        expect(report).to match(/\|#{issue}\s*\|(?:No table antiword misses|Table antiword misses: [^\n]+ at [^\n]+)/i)
      end
      expect(report).not_to match(/awaits the lane runner|still unverified/)
    end
  end
end
