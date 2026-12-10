# frozen_string_literal: true

class SyncLog < ApplicationRecord
  RETENTION = 12.months

  belongs_to :shop
  belongs_to :import
  has_many :sync_batches, dependent: :destroy
  has_many :sync_log_rows, dependent: :destroy

  validates :api_version, :location_gid, :started_at, presence: true

  # F10: sync logs expire 12 months from creation (uninstall does not extend).
  scope :retention_expired, ->(as_of: Time.current) {
    where("created_at < ?", as_of - RETENTION)
  }
end
