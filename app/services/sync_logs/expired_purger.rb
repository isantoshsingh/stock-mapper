# frozen_string_literal: true

module SyncLogs
  # Gate C / F10: purge sync logs (and cascaded rows/batches) after 12 months.
  class ExpiredPurger
    def initialize(as_of: Time.current)
      @as_of = as_of
    end

    def call
      purged = 0
      SyncLog.retention_expired(as_of: @as_of).find_each do |sync_log|
        Import.where(active_sync_log_id: sync_log.id).update_all(
          active_sync_log_id: nil,
          updated_at: Time.current
        )
        sync_log.destroy!
        purged += 1
      end
      purged
    end
  end
end
