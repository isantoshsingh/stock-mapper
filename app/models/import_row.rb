# frozen_string_literal: true

class ImportRow < ApplicationRecord
  STATUSES = %w[matched unmatched ambiguous invalid].freeze
  APPLY_OUTCOMES = %w[
    applied
    conflict
    failed
    skipped
    likely_applied
    needs_reconciliation
  ].freeze

  belongs_to :shop
  belongs_to :import
  belongs_to :sync_batch, optional: true

  validates :row_number, :status, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :apply_outcome, inclusion: { in: APPLY_OUTCOMES }, allow_nil: true
  validates :row_number, uniqueness: { scope: :import_id }

  scope :eligible, -> {
    where(status: "matched", apply_outcome: nil)
      .where.not(proposed_quantity: nil)
      .where.not(preview_available_quantity: nil)
      .where.not(inventory_item_gid: nil)
  }

  def eligible_for_apply?
    status == "matched" &&
      apply_outcome.nil? &&
      proposed_quantity.present? &&
      preview_available_quantity.present? &&
      inventory_item_gid.present?
  end

  def terminal_apply_outcome?
    apply_outcome.present?
  end
end
