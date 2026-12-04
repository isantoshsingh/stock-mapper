# frozen_string_literal: true

class SyncLogRow < ApplicationRecord
  belongs_to :sync_log
  belongs_to :import_row, optional: true

  validates :row_number, :status, presence: true
end
