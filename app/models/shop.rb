# frozen_string_literal: true

class Shop < ApplicationRecord
  include ShopifyApp::ShopSessionStorage

  has_one :shop_setting, dependent: :destroy
  has_many :supplier_mappings, dependent: :destroy
  has_many :imports, dependent: :destroy
  has_many :sku_index_refreshes, dependent: :destroy
  has_many :shop_variant_skus, dependent: :destroy
  has_many :sync_logs, dependent: :destroy
  has_many :sync_batches, dependent: :destroy

  scope :installed, -> { where(uninstalled_at: nil) }
  scope :uninstalled, -> { where.not(uninstalled_at: nil) }

  before_save :clear_uninstalled_at_when_token_restored

  class << self
    # Override shopify_app session lookup so blank/revoked tokens never become
    # usable ShopifyAPI sessions (jobs cannot recover via token exchange).
    def retrieve(id)
      shop = find_by(id: id)
      return unless shop&.session_usable?

      construct_session(shop)
    end

    def retrieve_by_shopify_domain(domain)
      shop = find_by(shopify_domain: domain)
      return unless shop&.session_usable?

      construct_session(shop)
    end
  end

  def api_version
    ShopifyApp.configuration.api_version
  end

  def setting
    shop_setting || create_shop_setting!
  rescue ActiveRecord::RecordNotUnique
    reload_shop_setting || create_shop_setting!
  end

  def location_configured?
    setting.location_gid.present? && setting.location_verified_at.present?
  end

  def uninstalled?
    uninstalled_at.present?
  end

  def session_usable?
    !uninstalled? && shopify_token.present?
  end

  # PRODUCT_SPEC F10 Option B: clear credentials and stop writes; retain data until shop/redact.
  def mark_uninstalled!
    transaction do
      in_flight = sync_batches.where(state: %w[pending sending unknown])
      uncertain_import_ids = in_flight.distinct.pluck(:import_id)

      in_flight.update_all(
        state: "needs_reconciliation_abandoned",
        error_message: "Shop uninstalled during apply",
        updated_at: Time.current
      )

      # Abandoned writes stay uncertain. Block apply of the old preview after reinstall.
      if uncertain_import_ids.any?
        imports.where(id: uncertain_import_ids).update_all(
          state: "needs_reconciliation",
          apply_lock_token: nil,
          error_message: "Apply interrupted because the app was uninstalled. Build a fresh preview before applying again.",
          last_user_activity_at: Time.current,
          updated_at: Time.current
        )
      end

      imports.where(state: "applying").update_all(
        state: "preview_ready",
        apply_lock_token: nil,
        error_message: "Apply interrupted because the app was uninstalled.",
        last_user_activity_at: Time.current,
        updated_at: Time.current
      )
      imports.where(state: %w[matching mapped]).update_all(
        state: "matching_failed",
        error_message: "Preview interrupted because the app was uninstalled.",
        last_user_activity_at: Time.current,
        updated_at: Time.current
      )
      # Idempotent credential clear even if already uninstalled.
      update_columns(
        uninstalled_at: uninstalled_at || Time.current,
        shopify_token: "",
        refresh_token: nil,
        refresh_token_expires_at: nil,
        expires_at: nil,
        updated_at: Time.current
      )
    end
  end


  private

  # Reinstall / token exchange writes a new offline token onto the same shop row.
  def clear_uninstalled_at_when_token_restored
    return unless will_save_change_to_shopify_token?
    return if shopify_token.blank?

    self.uninstalled_at = nil
  end
end
