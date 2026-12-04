# frozen_string_literal: true

require_relative 'base'

module Ituob
  module Verifiers
    # Check a parsed backfill patch before writing it.
    class MojibakeDetector < Base
      # Translate each UTF-8 byte range into the characters it would produce
      # when misread as Windows-1252. Some decoders preserve undefined bytes.
      def self.misread_bytes(range)
        chars = range.map do |byte|
          [byte].pack('C').force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8)
        rescue Encoding::UndefinedConversionError
          byte.chr(Encoding::UTF_8)
        end
        "[#{Regexp.escape(chars.join)}]"
      end
      private_class_method :misread_bytes

      continuation = misread_bytes(0x80..0xBF)
      # Allow accented capitals before NBSP in prose, except for Â and Ã:
      # those pairs are common misreads of NBSP and à, respectively.
      non_nbsp_continuation = misread_bytes((0x80..0xBF).to_a - [0xA0])
      # Punctuation, symbols and superscript numbers can be literal text
      # after a letter or multiplication sign. Keep Â and Ã eligible
      # because they commonly lead misread Latin text.
      literal_pair = /(?![ÂÃ])[\p{L}×][\p{P}\p{S}\p{N}]/
      # Quotes, dashes and ellipses can appear together after a word.
      literal_punctuation = /\p{L}\p{P}{2}/
      MOJIBAKE = Regexp.union(
        /[\u0080-\u009F\uFFFD]/,
        /[ÂÃ]\u00A0/,
        /(?!#{literal_pair})#{misread_bytes(0xC2..0xDF)}#{non_nbsp_continuation}/,
        /(?!#{literal_punctuation})#{misread_bytes(0xE0..0xEF)}#{continuation}{2}/,
        /#{misread_bytes(0xF0..0xF4)}#{continuation}{3}/
      ).freeze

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
        unless value.encoding == Encoding::UTF_8
          errors << "#{path}: expected UTF-8, got #{value.encoding.name}"
          return
        end

        unless value.valid_encoding?
          errors << "#{path}: invalid #{value.encoding.name}"
          return
        end

        value.scan(MOJIBAKE) { |match| errors << "#{path}: possible mojibake #{match.dump}" }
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
