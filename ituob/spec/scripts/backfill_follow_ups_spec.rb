# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Backfill follow-up issue drafts' do
  let(:drafts) do
    File.read(File.expand_path('../../../docs/backfill/follow-ups.adoc', __dir__))
        .split(/^== /).drop(1)
  end

  let(:scope) { '213-07-register-scope-baseline-how-far-back-eac' }
  let(:driver) { '213-04-phase-c-driver-one-refs-original-to-an-i' }

  it 'includes the register baseline and transcription driver in the Phase D issue' do
    draft = drafts.find { |section| section.include?('Title:: Backfill Phase D') }
    expect(draft).to include(scope, driver)
  end

  it 'identifies both sources of website provenance in the website issue' do
    draft = drafts.find { |section| section.include?('Title:: Show backfill provenance') }
    expect(draft).to include(driver, '213-04-checksummed-rate-limited-downloader-and')
  end

  it 'identifies the register baseline in the #100 parity issue' do
    draft = drafts.find { |section| section.include?('Title:: Check backfill scope') }
    expect(draft).to include(scope)
  end

  it 'distinguishes the inventory generator and refs import in the deeper archive issue' do
    draft = drafts.find { |section| section.include?('Title:: Backfill: locate sources') }
    expect(draft).to include('213-02-inventory-generator-classify-every-1-134',
                             '213-02-inventory-from-the-refs-manifest-plus-re')
  end
end
