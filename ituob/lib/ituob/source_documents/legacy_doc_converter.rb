# frozen_string_literal: true

require 'open3'
require 'ituob/legacy'

module Ituob
  module SourceDocuments
    # Read legacy .doc files, including WinWord 2.0, as cleaned UTF-8.
    # Keep antiword's table lines in reading order for Legacy::TableLayout.
    class LegacyDocConverter
      class ConversionError < StandardError; end

      EXECUTABLE = 'antiword'

      def self.available?
        !executable_path.nil?
      end

      def self.executable_path
        ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).each do |dir|
          candidate = File.join(dir, EXECUTABLE)
          return candidate if File.file?(candidate) && File.executable?(candidate)
        end
        nil
      end

      def self.read(path)
        new.read(path)
      end

      def read(path)
        source = File.expand_path(path)
        text = Legacy::TextCleanup.clean(convert(source))
        Document.new(source_path: source, paragraphs: text.lines(chomp: true).reject { |line| line.strip.empty? },
                     tables: [], conversion: :antiword)
      end

      private

      def convert(path)
        output, error, status = Open3.capture3(EXECUTABLE, '-m', 'cp1252.txt', '-w', '0', path, binmode: true)
        raise ConversionError, "antiword could not read #{path}: #{decode(error).strip}" unless status.success?

        decode(output)
      rescue Errno::ENOENT
        raise ConversionError, 'antiword is required to read legacy .doc files; install antiword and put it on PATH'
      end

      def decode(bytes)
        bytes.dup.force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8, undef: :replace)
      end
    end
  end
end
