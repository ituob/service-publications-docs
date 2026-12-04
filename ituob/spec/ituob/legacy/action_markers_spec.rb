# frozen_string_literal: true

require 'spec_helper'
require 'ituob/legacy/action_markers'

RSpec.describe Ituob::Legacy::ActionMarkers do
  { nineties: 567, noughties: 707 }.each do |era, issue_number|
    %w[ADD SUP REP LIR MOD DEL].each do |marker|
      it "maps #{marker} in #{era} to an action type" do
        action = described_class.resolve(marker, issue_number: issue_number, era: era)

        expect(action).to be_a(Ituob::Registers::ActionType)
        expect(action.value).to eq(marker)
      end
    end
  end

  it 'normalizes ADD* to ADD' do
    expect(described_class.resolve('ADD*', issue_number: 567, era: :nineties))
      .to eql(Ituob::Registers::ActionType.coerce('ADD'))
  end

  ['ADD-x', 'ADDED', 'ADD/SUP', 'ADD1', 'ADD)', 'SEED', 'ADD: Addition'].each do |marker|
    it "records #{marker.inspect} as a finding" do
      result = described_class.resolve(marker, issue_number: 707, era: :noughties)

      expect(result).to be_a(described_class::Finding)
      expect(result).to have_attributes(raw_marker: marker, issue_number: 707, era: :noughties,
                                        reason: 'not in c6 catalogue (not yet assessed)')
    end
  end
end
