# frozen_string_literal: true

require 'spec_helper'
require 'ituob/legacy'

RSpec.describe Ituob::Legacy::TableLayout do
  let(:document) { Ituob::SourceDocuments::Document.new(paragraphs: [], tables: []) }

  [707, 954].each do |number|
    it "selects a layout for issue #{number}" do
      expect(described_class.read(document, issue_number: number)).to eq([])
    end
  end

  it 'rejects issue 955' do
    expect { described_class.read(document, issue_number: 955) }
      .to raise_error(ArgumentError, 'No table layout for issue 955')
  end

  # Add the E.118 and ISPC header and row assertions from the refs antiword
  # excerpt once it is available under spec/fixtures/legacy_doc/2000s/.
end
