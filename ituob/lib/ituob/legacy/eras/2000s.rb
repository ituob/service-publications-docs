# frozen_string_literal: true

module Ituob
  module Legacy
    module Eras
      # Estimated from inventory.yaml until c6 assesses the source layouts.
      NOUGHTIES = (707..954)
    end
  end
end

Ituob::Legacy::TableLayout.register(
  Ituob::Legacy::Eras::NOUGHTIES,
  headers: {
    e118: {
      country: %r{\A(?:country|geographical area|country\s*(?:/|or)\s*(?:geographical )?area)\z}i,
      company: %r{\A(?:company|issuer)(?:[ /]+(?:name|and|address))+\z}i,
      iin: /\A(?:IIN|issuer identifi(?:er|cation) number)\z/i,
      contact: %r{\Acontact(?: person|[ /]+(?:name|and|address))*\z}i,
      effective_date: /\A(?:effective date|date of effect)\z/i
    },
    ispc: {
      ispc: /\A(?:ISPC|international signalling point code)\z/i,
      name: /\A(?:(?:name of (?:the )?)?signall?ing point(?: name)?|SP name)\z/i,
      operator: /\A(?:(?:name of (?:the )?)?(?:signall?ing point )?operator(?: name)?)\z/i
    }
  },
  required: { e118: %i[country company iin], ispc: %i[ispc name operator] },
<<<<<<< HEAD
  # Estimated until c6 assesses the source layouts; the reassembler only acts when a header group repeats on one line.
  multi_column: %i[e118],
=======
  # Estimated until c6 assesses the source layouts; the card's example is one country spanning several operator rows.
  spanning: { e118: %i[country] },
>>>>>>> origin/main
  legend: /\A(?:[A-Z]{2,5}\s*:|Codes de points|C[oó]digos de puntos|[_-]{3,}\z|\*)/i
)
