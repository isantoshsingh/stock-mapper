# frozen_string_literal: true

class Import < ApplicationRecord
  STATES = %w[
    uploaded
    awaiting_header_confirmation
    awaiting_mapping
    mapped
    matching
    preview_ready
    applying
    applied
    cancelled
    matching_failed
    failed
    needs_reconciliation
  ].freeze

  belongs_to :shop
  belongs_to :supplier_mapping, optional: true
  belongs_to :sku_index_refresh, optional: true
  has_one_attached :source_file
  # Destroy audit/write records before staged rows so import_row FKs do not block cleanup.
  has_many :sync_batches, dependent: :destroy
  has_many :sync_logs, dependent: :destroy
  has_many :import_rows, dependent: :destroy

  validates :state, inclusion: { in: STATES }
  validate :belongs_to_shop_mapping

  scope :for_shop, ->(shop) { where(shop_id: shop.id) }
  STALE_APPLYING_AFTER = 2.hours
  CSV_RETENTION = 30.days

  # F10: CSV + staged rows expire 30 days after last meaningful user activity.
  scope :csv_retention_expired, ->(as_of: Time.current) {
    where("COALESCE(imports.last_user_activity_at, imports.created_at) < ?", as_of - CSV_RETENTION)
  }
  # Skip already-purged shells so daily scans stay bounded.
  scope :with_csv_payload, -> {
    left_joins(:source_file_attachment)
      .where(
        <<~SQL.squish
          active_storage_attachments.id IS NOT NULL
          OR EXISTS (SELECT 1 FROM import_rows WHERE import_rows.import_id = imports.id)
          OR COALESCE(jsonb_array_length(sample_rows), 0) > 0
        SQL
      )
  }

  def touch_user_activity!
    update_column(:last_user_activity_at, Time.current)
  end

  def csv_purged?
    !source_file.attached? && !import_rows.exists? && Array(sample_rows).empty?
  end

  def csv_retention_expired?(as_of: Time.current)
    anchor = last_user_activity_at || created_at
    anchor.present? && anchor < (as_of - CSV_RETENTION)
  end

  def dialect_warning_list
    return [] if dialect_warnings.blank?

    dialect_warnings.split("\n").map(&:strip).reject(&:blank?)
  end

  def apply_blocked_without_location?
    !shop.location_configured?
  end

  def preview_ready?
    state == "preview_ready"
  end

  def needs_reconciliation?
    state == "needs_reconciliation"
  end

  def preview_location_current?
    return false unless shop.location_configured?
    return false if preview_location_gid.blank?

    shop.setting.location_gid == preview_location_gid
  end

  # Blocked until a fresh preview clears uncertainty (PRODUCT_SPEC §4.4.3).
  def can_apply?
    preview_ready? &&
      !needs_reconciliation? &&
      eligible_count.positive? &&
      !apply_blocked_without_location? &&
      preview_location_current? &&
      !unresolved_apply_uncertainty?
  end

  # Linked uncertain batches must be resolved with a fresh preview (which restages rows).
  def unresolved_apply_uncertainty?
    import_rows.where(apply_outcome: "needs_reconciliation").exists? ||
      import_rows.joins(:sync_batch).where(
        sync_batches: { state: %w[needs_reconciliation needs_reconciliation_abandoned] }
      ).exists?
  end

  def normalization_rules
    {
      "strip_leading_zeros" => strip_leading_zeros,
      "strip_dashes" => strip_dashes
    }
  end

  def claim_applying!
    now = Time.current
    updated = self.class.where(id: id, state: "preview_ready").update_all(
      state: "applying",
      apply_confirmed_at: now,
      apply_lock_token: nil,
      last_user_activity_at: now,
      updated_at: now
    )
    if updated == 1
      reload
      return true
    end

    updated = self.class.where(id: id, state: "applying")
      .where("apply_confirmed_at < ?", STALE_APPLYING_AFTER.ago)
      .update_all(
        apply_confirmed_at: now,
        apply_lock_token: nil,
        last_user_activity_at: now,
        updated_at: now,
        error_message: nil
      )
    if updated == 1
      reload
      true
    else
      false
    end
  end

  # Single-flight claim for ApplyJob. Returns the claim token or nil.
  def claim_apply_job!
    token = SecureRandom.uuid
    now = Time.current
    updated = self.class.where(id: id, state: "applying", apply_lock_token: nil).update_all(
      apply_lock_token: token,
      updated_at: now
    )
    if updated == 1
      reload
      return token
    end

    updated = self.class.where(id: id, state: "applying")
      .where("apply_confirmed_at < ?", STALE_APPLYING_AFTER.ago)
      .update_all(
        apply_lock_token: token,
        apply_confirmed_at: now,
        updated_at: now
      )
    updated == 1 ? token : nil
  end

  def release_apply_job_claim!(token)
    return if token.blank?

    self.class.where(id: id, apply_lock_token: token).update_all(
      apply_lock_token: nil,
      updated_at: Time.current
    )
  end

  # Single-flight claim for ReconcileJob while import remains needs_reconciliation.
  def claim_reconcile_job!
    token = SecureRandom.uuid
    updated = self.class.where(id: id, state: "needs_reconciliation", apply_lock_token: nil).update_all(
      apply_lock_token: token,
      updated_at: Time.current
    )
    if updated == 1
      reload
      token
    else
      nil
    end
  end

  def release_reconcile_job_claim!(token)
    release_apply_job_claim!(token)
  end

  private

  def belongs_to_shop_mapping
    return if supplier_mapping.blank?
    return if supplier_mapping.shop_id == shop_id

    errors.add(:supplier_mapping, "must belong to the same shop")
  end
end
