# frozen_string_literal: true

module Ituob
  module SourceDocuments
    # Read a legacy .doc file with antiword, retaining printed table lines
    # for Legacy::TableLayout. Document#conversion records :antiword.
    class DocReader
      def self.read(path)
        new.read(path)
      end

      def read(path)
        LegacyDocConverter.read(path)
      end
    end
  end
end
