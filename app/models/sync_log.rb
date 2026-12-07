# frozen_string_literal: true

class SyncLog < ApplicationRecord
  belongs_to :shop
  belongs_to :import
  has_many :sync_batches, dependent: :destroy
  has_many :sync_log_rows, dependent: :destroy

  validates :api_version, :location_gid, :started_at, presence: true
end
