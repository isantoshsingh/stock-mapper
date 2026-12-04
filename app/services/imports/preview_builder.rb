# frozen_string_literal: true

module Imports
  class PreviewBuilder
    Result = Struct.new(:success?, :import, :error, keyword_init: true)

    def initialize(import, index_client: nil, eligibility_client: nil)
      @import = import
      @index_client = index_client
      @eligibility_client = eligibility_client
    end

    def call
      return fail_matching!("Import is not ready for matching.") unless %w[mapped matching preview_ready needs_reconciliation].include?(@import.state)
      return fail_matching!("Select an inventory location before preview.") if @import.apply_blocked_without_location?
      return fail_matching!("Mapping columns are incomplete.") if @import.sku_column.blank? || @import.quantity_column.blank?

      sync_normalization_flags!
      normalizer = Skus::Normalizer.for_rules(
        strip_leading_zeros: @import.strip_leading_zeros,
        strip_dashes: @import.strip_dashes
      )

      claimed = Import.where(id: @import.id, state: %w[mapped matching preview_ready needs_reconciliation]).update_all(
        state: "matching",
        normalization_fingerprint: normalizer.fingerprint,
        strip_leading_zeros: @import.strip_leading_zeros,
        strip_dashes: @import.strip_dashes,
        error_message: nil,
        last_user_activity_at: Time.current,
        updated_at: Time.current
      )
      return fail_matching!("Import was cancelled or is no longer ready for matching.") if claimed != 1

      @import.reload

      refresher = Skus::IndexRefresher.new(
        @import.shop,
        normalizer: normalizer,
        client: @index_client
      )

      begin
        # Network I/O outside the shop lock.
        refresher.prepare!
      rescue StandardError => e
        refresher.persist_failure!(e)
        return fail_matching!("SKU index refresh failed: #{e.message}")
      end

      refresh = nil
      # Hold the shop lock across index swap + staging + matching so a concurrent
      # preview cannot delete_all the snapshot this import is about to match.
      @import.shop.with_lock do
        @import.reload
        return failure("Import was cancelled.") if @import.state == "cancelled"

        refresh = refresher.commit!
        RowStager.new(@import, normalizer: normalizer).call
        Matcher.new(@import, refresh: refresh).call
      end

      @import.reload
      return failure("Import was cancelled.") if @import.state == "cancelled"

      location = @import.shop.setting
      EligibilityChecker.new(
        @import,
        location_gid: location.location_gid,
        client: @eligibility_client
      ).call

      @import.reload
      return failure("Import was cancelled.") if @import.state == "cancelled"

      counts = summarize_counts
      published = Import.where(id: @import.id, state: "matching").update_all(
        state: "preview_ready",
        sku_index_refresh_id: refresh.id,
        preview_built_at: Time.current,
        preview_location_gid: location.location_gid,
        preview_location_name: location.location_name,
        matched_count: counts[:matched],
        unmatched_count: counts[:unmatched],
        ambiguous_count: counts[:ambiguous],
        invalid_count: counts[:invalid],
        eligible_count: counts[:eligible],
        distinct_sku_count: counts[:distinct_skus],
        last_user_activity_at: Time.current,
        error_message: nil,
        updated_at: Time.current
      )

      if published != 1
        return failure("Import was cancelled.")
      end

      Result.new(success?: true, import: @import.reload, error: nil)
    rescue Skus::IndexRefresher::Error, RowStager::Error, Matcher::Error => e
      fail_matching!(e.message)
    rescue StandardError => e
      Rails.logger.error("[PreviewBuilder] #{e.class}: #{e.message}")
      fail_matching!("Preview failed unexpectedly. Retry preview build.")
    end

    private

    def sync_normalization_flags!
      mapping = @import.supplier_mapping
      return unless mapping

      @import.strip_leading_zeros = mapping.strip_leading_zeros
      @import.strip_dashes = mapping.strip_dashes
    end

    def summarize_counts
      rows = @import.import_rows.reload
      {
        matched: rows.count { |r| r.status == "matched" },
        unmatched: rows.count { |r| r.status == "unmatched" },
        ambiguous: rows.count { |r| r.status == "ambiguous" },
        invalid: rows.count { |r| r.status == "invalid" },
        eligible: rows.count(&:eligible_for_apply?),
        distinct_skus: rows.reject { |r| r.normalized_sku.blank? }.map(&:normalized_sku).uniq.size
      }
    end

    def fail_matching!(message)
      Import.where(id: @import.id, state: %w[matching mapped preview_ready needs_reconciliation]).update_all(
        state: "matching_failed",
        error_message: message,
        last_user_activity_at: Time.current,
        updated_at: Time.current
      )
      @import.reload
      Result.new(success?: false, import: @import, error: message)
    end

    def failure(message)
      Result.new(success?: false, import: @import, error: message)
    end
  end
end
