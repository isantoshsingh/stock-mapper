# frozen_string_literal: true

module Imports
  # Gate C / F10: purge uploaded CSV + staged rows after 30 days of inactivity.
  # Keeps the Import shell and sync logs (12-month retention).
  class ExpiredCsvPurger
    def initialize(as_of: Time.current)
      @as_of = as_of
    end

    def call
      purged = 0
      Import.csv_retention_expired(as_of: @as_of).find_each do |import|
        next if import.csv_purged?

        purge!(import)
        purged += 1
      end
      purged
    end

    private

    def purge!(import)
      import.source_file.purge if import.source_file.attached?

      Import.transaction do
        import.import_rows.delete_all
        import.update_columns(
          sample_rows: [],
          byte_size: nil,
          content_type: nil,
          updated_at: Time.current
        )
      end
    end
  end
end
