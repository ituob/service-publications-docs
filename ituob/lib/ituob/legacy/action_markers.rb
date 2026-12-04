# frozen_string_literal: true

module Ituob
  module Legacy
    # Resolves assessed markers within the caller's era.
    module ActionMarkers
      Finding = Data.define(:raw_marker, :issue_number, :era, :reason)

      NINETIES = {
        'ADD' => 'ADD', 'SUP' => 'SUP', 'REP' => 'REP',
        'LIR' => 'LIR', 'MOD' => 'MOD', 'DEL' => 'DEL'
      }.freeze
      NOUGHTIES = NINETIES.dup.freeze
      BY_ERA = { nineties: NINETIES, noughties: NOUGHTIES }.freeze

      def self.resolve(raw_marker, issue_number:, era:)
        catalogue = BY_ERA.fetch(era) { raise ArgumentError, "Unknown legacy marker era: #{era.inspect}" }
        token = Catalogs::ActionTypes.normalize(raw_marker)
        action = catalogue[token]
        return Registers::ActionType.coerce(action) if action

        Finding.new(raw_marker: raw_marker, issue_number: issue_number, era: era,
                    reason: 'not in c6 catalogue (not yet assessed)')
      end
    end
  end
end
