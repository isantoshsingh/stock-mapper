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
      Import.csv_retention_expired(as_of: @as_of).with_csv_payload.find_each do |import|
        purged += 1 if purge!(import)
      rescue StandardError => e
        Rails.logger.error("[ExpiredCsvPurger] import=#{import.id} #{e.class}: #{e.message}")
      end
      purged
    end

    private

    def purge!(import)
      attachment_to_purge = nil

      Import.transaction do
        locked = Import.lock.find_by(id: import.id)
        return false if locked.nil?
        # Recheck under lock so concurrent touch_user_activity! / apply keeps the import.
        return false unless locked.csv_retention_expired?(as_of: @as_of)
        return false if locked.csv_purged?

        attachment_to_purge = locked.source_file.attachment
        locked.import_rows.delete_all
        locked.update_columns(
          sample_rows: [],
          byte_size: nil,
          content_type: nil,
          updated_at: Time.current
        )
      end

      attachment_to_purge&.purge
      true
    end
  end
end
