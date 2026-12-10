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
        purged += 1 if purge!(sync_log)
      rescue StandardError => e
        Rails.logger.error("[ExpiredPurger] sync_log=#{sync_log.id} #{e.class}: #{e.message}")
      end
      purged
    end

    private

    def purge!(sync_log)
      SyncLog.transaction do
        locked = SyncLog.lock.find_by(id: sync_log.id)
        return false if locked.nil?
        return false unless locked.created_at < (@as_of - SyncLog::RETENTION)

        Import.where(active_sync_log_id: locked.id).update_all(
          active_sync_log_id: nil,
          updated_at: Time.current
        )
        # Avoid dependent: :destroy loading huge associations into memory.
        SyncBatch.where(sync_log_id: locked.id).delete_all
        SyncLogRow.where(sync_log_id: locked.id).delete_all
        locked.delete
      end
      true
    end
  end
end
