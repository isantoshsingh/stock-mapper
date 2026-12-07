# frozen_string_literal: true

class SyncBatch < ApplicationRecord
  STATES = %w[
    pending
    sending
    succeeded
    conflict
    failed
    unknown
    needs_reconciliation
    needs_reconciliation_abandoned
  ].freeze

  TERMINAL_STATES = %w[
    succeeded
    conflict
    failed
    needs_reconciliation
    needs_reconciliation_abandoned
  ].freeze

  belongs_to :shop
  belongs_to :import
  belongs_to :sync_log
  belongs_to :import_row, optional: true

  validates :batch_sequence, :idempotency_key, :reference_document_uri, :api_version, :state, presence: true
  validates :idempotency_key, uniqueness: true
  validates :state, inclusion: { in: STATES }
  validates :batch_sequence, uniqueness: { scope: :import_id }

  def terminal?
    TERMINAL_STATES.include?(state)
  end

  def retry_window_expired?
    return false if first_sent_at.blank?

    first_sent_at < 2.hours.ago
  end
end
