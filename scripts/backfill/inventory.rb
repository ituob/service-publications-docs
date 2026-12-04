# frozen_string_literal: true

module Backfill
  # Class rules for the backfill inventory (spd#149). Pure functions: no disk I/O.
  module Inventory
    FIRST = 1
    LAST = 1343
    ISSUES_PER_YEAR = 24
    MONTHS_PER_ISSUE = 12.0 / ISSUES_PER_YEAR

    module_function

    # [year, month] from a publication_date string ("1998-06-01" or "2010-10-01T18:40:24.637Z").
    def year_month(publication_date)
      m = publication_date.to_s.match(/\A(\d{4})-(\d{2})/)
      m && [m[1].to_i, m[2].to_i]
    end

    # held: { number => publication_date string }. Returns the entry for every number FIRST..LAST.
    def classify(held, reference_docs: [], holdings: {}, dispositions: {})
      anchors = held.filter_map { |n, d| (ym = year_month(d)) && [n, ym] }.sort.to_h
      docs = reference_docs.to_set
      (FIRST..LAST).map do |number|
        row = entry(number, held.key?(number), anchors, docs.include?(number))
        apply_holdings(row, holdings.fetch(number, {}))
        apply_disposition(row, dispositions.fetch(number, {}))
      end
    end

    def entry(number, held, anchors, doc)
      evidence = []
      if held
        year, = anchors[number]
        evidence << "ob-issues/#{number}/meta.yaml"
        source = year ? 'publication_date' : 'unknown'
      else
        year = estimate_year(number, anchors)
        evidence << 'no ob-issues directory'
        source = year ? 'estimated' : 'unknown'
      end
      evidence << "itu-ob-data/reference-docs holds OB.#{number}" if doc
      {
        'number' => number,
        'class' => held ? 'a' : 'unresolved',
        'expected_year' => year,
        'year_source' => source,
        'local_evidence' => { 'ob_issues_dir' => held, 'reference_doc' => doc },
        'evidence' => evidence
      }
    end

    def apply_holdings(row, files)
      return if files.empty?

      if row['class'] == 'a'
        row['distribution_only'] = files.keys
      else
        row['class'] = 'b'
        row['evidence'].concat(files.keys)
      end
    end

    def apply_disposition(row, disposition)
      row.merge!(disposition.slice('class', 'route', 'note'))
      row['evidence'].concat(disposition.values_at('reason', 'route', 'note').compact)
      row
    end

    # Twice-monthly schedule anchored on the nearest dated held issue (the lower one on a tie).
    def estimate_year(number, anchors)
      return nil if anchors.empty?

      nearest = anchors.keys.min_by { |a| [(a - number).abs, a] }
      year, month = anchors[nearest]
      months = year * 12 + (month - 1) + ((number - nearest) * MONTHS_PER_ISSUE).floor
      months / 12
    end
  end
end
