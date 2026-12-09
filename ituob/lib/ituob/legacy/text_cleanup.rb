# frozen_string_literal: true

module Ituob
  module Legacy
    # Clean decoded UTF-8 WinWord 2.0 text. Preserve NBSP in prose under policy G5.
    module TextCleanup
      # Word stores Symbol bytes at U+F000 + byte. Keep this list limited to
      # known glyphs because other fonts also use that private-use range.
      REPLACEMENTS = {
        "\u0081" => "\uFFFD", # CP1252: undefined byte 81
        "\u008D" => "\uFFFD", # CP1252: undefined byte 8D
        "\u008F" => "\uFFFD", # CP1252: undefined byte 8F
        "\u0090" => "\uFFFD", # CP1252: undefined byte 90
        "\u009D" => "\uFFFD", # CP1252: undefined byte 9D
        "\u00AD" => '',       # Word optional hyphen
        "\uF02D" => "\u2212", # Adobe symbol.txt: 2D, minus
        "\uF06D" => "\u03BC", # Adobe symbol.txt: 6D, Greek mu
        "\uF0A3" => "\u2264", # Adobe symbol.txt: A3, less than or equal
        "\uF0AE" => "\u2192", # Adobe symbol.txt: AE, right arrow
        "\uF0B0" => "\u00B0", # Adobe symbol.txt: B0, degree
        "\uF0B1" => "\u00B1", # Adobe symbol.txt: B1, plus-minus
        "\uF0B3" => "\u2265", # Adobe symbol.txt: B3, greater than or equal
        "\uF0B4" => "\u00D7", # Adobe symbol.txt: B4, multiply
        "\uF0B7" => "\u2022", # Adobe symbol.txt: B7, bullet
        "\uF0B8" => "\u00F7", # Adobe symbol.txt: B8, divide
        "\uF0D7" => "\u22C5" # Adobe symbol.txt: D7, dot operator
      }.freeze

      LEGACY_CHARACTERS = Regexp.union(REPLACEMENTS.keys).freeze

      def self.clean(text)
        utf8 = case text.encoding
               when Encoding::UTF_8 then text
               when Encoding::BINARY then text.dup.force_encoding(Encoding::UTF_8)
               else text.encode(Encoding::UTF_8) if text.valid_encoding?
               end
        raise ArgumentError, "invalid encoding (#{text.encoding.name})" unless utf8&.valid_encoding?

        utf8.gsub(LEGACY_CHARACTERS, REPLACEMENTS)
      rescue EncodingError
        raise ArgumentError, "invalid encoding (#{text.encoding.name})"
      end
    end
  end
end
