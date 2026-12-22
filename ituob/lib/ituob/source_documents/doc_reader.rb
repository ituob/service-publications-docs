# frozen_string_literal: true

module Ituob
  module SourceDocuments
    # Prefer antiword for legacy .doc files and retain soffice when antiword
    # is unavailable. Document#conversion records which reader was used.
    class DocReader
      def self.read(path)
        new.read(path)
      end

      def read(path)
        return LegacyDocConverter.read(path) if !AntiwordConverter.available? && LegacyDocConverter.available?

        AntiwordConverter.read(path)
      end
    end
  end
end
