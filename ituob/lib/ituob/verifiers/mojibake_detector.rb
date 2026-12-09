# frozen_string_literal: true

require_relative 'base'

module Ituob
  module Verifiers
    # Check a parsed backfill patch before writing it.
    class MojibakeDetector < Base
      # Characters that CP1252 text holds legitimately.
      LEGITIMATE_SOURCE = /\A[\u00A0-\u00FFŒœŠšŸŽžƒ\u2013-\u2026‰‹›€™]\z/
      INVALID_CHARACTERS = /[\u0080-\u009F\uFFFD]/

      continuation = (0x80..0xBF).map do |byte|
        byte.chr(Encoding::Windows_1252).encode(Encoding::UTF_8)
      rescue Encoding::UndefinedConversionError
        nil
      end
      candidates = /[\u00C2-\u00F4][#{Regexp.escape(continuation.compact.join)}]+/
      SCAN_PATTERN = Regexp.union(INVALID_CHARACTERS, candidates).freeze

      def initialize(patch:)
        super()
        @patch = patch
      end

      def verify
        result = Result.new(name: name)
        scan(@patch, '$', result.errors)
        result
      end

      private

      def scan_hash(value, path, errors)
        value.each do |key, child|
          scan(key, "#{path} (key)", errors)
          scan(child, "#{path}[#{key.inspect}]", errors)
        end
      end

      def scan_string(value, path, errors)
        utf8 = normalize_encoding(value)
        unless utf8&.valid_encoding?
          errors << "#{path}: invalid encoding (#{value.encoding.name})"
          return
        end

        utf8.scan(SCAN_PATTERN) do |match|
          next unless INVALID_CHARACTERS.match?(match) || misdecoded?(match)

          errors << "#{path}: possible mojibake #{match.dump}"
        end
      end

      def normalize_encoding(value)
        return value if value.encoding == Encoding::UTF_8
        return value.dup.force_encoding(Encoding::UTF_8) if value.encoding == Encoding::BINARY

        value.encode(Encoding::UTF_8) if value.valid_encoding?
      rescue EncodingError
        nil
      end

      def misdecoded?(run)
        decoded = run.encode(Encoding::Windows_1252).force_encoding(Encoding::UTF_8)
        decoded.valid_encoding? && LEGITIMATE_SOURCE.match?(decoded)
      end

      def scan(value, path, errors)
        case value
        when Hash
          scan_hash(value, path, errors)
        when Array
          value.each_with_index { |child, index| scan(child, "#{path}[#{index}]", errors) }
        when String
          scan_string(value, path, errors)
        end
      end
    end
  end
end
