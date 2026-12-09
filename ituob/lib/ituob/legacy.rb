# frozen_string_literal: true

module Ituob
  # Layouts and amendment parsing for Bulletins published before the DOCX corpus.
  module Legacy
    autoload :ActionMarkers, 'ituob/legacy/action_markers'
    autoload :MultiColumnReassembler, 'ituob/legacy/multi_column_reassembler'
    autoload :TableLayout, 'ituob/legacy/table_layout'
    autoload :RowspanFiller, 'ituob/legacy/rowspan_filler'
    autoload :AmendmentAdapter, 'ituob/legacy/amendment_adapter'
    autoload :TextCleanup, 'ituob/legacy/text_cleanup'
  end
end
