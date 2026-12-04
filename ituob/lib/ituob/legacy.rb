# frozen_string_literal: true

module Ituob
  # Layouts and amendment parsing for Bulletins published before the DOCX corpus.
  module Legacy
    autoload :TableLayout, 'ituob/legacy/table_layout'
    autoload :RowspanFiller, 'ituob/legacy/rowspan_filler'
    autoload :AmendmentAdapter, 'ituob/legacy/amendment_adapter'
  end
end
