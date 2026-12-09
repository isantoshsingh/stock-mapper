# frozen_string_literal: true

module Inventory
  # PRODUCT_SPEC §4.4.5: read-only reconciliation for uncertain apply outcomes.
  # Never writes inventory, never mints a new idempotency key, never changes CAS values.
  # Batch state stays needs_reconciliation_* intentionally; row apply_outcome is the merchant signal.
  class Reconciler
    Result = Struct.new(:success?, :reconciled, :unresolved, :error, keyword_init: true)

    def initialize(import, eligibility_client: nil)
      @import = import
      @shop = import.shop
      @eligibility_client = eligibility_client
      @checker = Imports::EligibilityChecker.new(
        @import,
        location_gid: @import.preview_location_gid,
        client: eligibility_client
      )
    end

    def call
      return failure("Shop is uninstalled; Shopify reconciliation was abandoned.") if @shop.uninstalled?
      return failure("Import is not awaiting reconciliation.") unless @import.needs_reconciliation?
      return failure("Preview location is missing.") if @import.preview_location_gid.blank?

      rows = uncertain_rows.to_a
      if rows.empty?
        return Result.new(success?: true, reconciled: 0, unresolved: 0, error: nil)
      end

      reconciled = 0
      unresolved = 0

      rows.each do |row|
        break unless still_reconciling?

        case reconcile_row!(row)
        when :resolved
          reconciled += 1
        else
          unresolved += 1
        end
      end

      return aborted_by_state_change! unless still_reconciling?

      refresh_sync_log!
      # Banner only when this run inspected rows; empty re-run keeps prior copy.
      update_import_banner!(reconciled, unresolved) if reconciled.positive? || unresolved.positive?

      Result.new(success?: true, reconciled: reconciled, unresolved: unresolved, error: nil)
    end

    private

    def still_reconciling?
      @import.reload.needs_reconciliation?
    end

    def aborted_by_state_change!
      failure("Import left reconciliation before completion (fresh preview or state change).")
    end

    def uncertain_rows
      # Include nil apply_outcome rows whose batch was abandoned/uncertain on uninstall mid-send.
      @import.import_rows
        .left_outer_joins(:sync_batch)
        .where(
          <<~SQL.squish,
            import_rows.apply_outcome = :needs_reconciliation
            OR (
              import_rows.apply_outcome IS NULL
              AND sync_batches.state IN (:batch_states)
            )
          SQL
          needs_reconciliation: "needs_reconciliation",
          batch_states: %w[needs_reconciliation needs_reconciliation_abandoned]
        )
        .includes(:sync_batch)
        .distinct
        .order(:row_number)
    end

    def reconcile_row!(row)
      batch = row.sync_batch
      if batch&.state == "needs_reconciliation_abandoned"
        row.update!(
          apply_outcome: row.apply_outcome.presence || "needs_reconciliation",
          apply_reason: "Reconciliation skipped: apply was abandoned on uninstall. Build a fresh preview."
        )
        return :unresolved
      end

      if row.proposed_quantity == row.preview_available_quantity
        row.update!(
          apply_outcome: "needs_reconciliation",
          apply_reason: "Reconciliation: proposed equals preview (#{row.proposed_quantity}); outcome is indistinguishable. Build a fresh preview."
        )
        return :unresolved
      end

      available = current_available(row)
      if available.nil?
        row.update!(
          apply_outcome: "needs_reconciliation",
          apply_reason: "Reconciliation: could not read Shopify available quantity. Retry check or build a fresh preview."
        )
        return :unresolved
      end

      if available == row.proposed_quantity
        row.update!(
          apply_outcome: "likely_applied",
          apply_reason: "Reconciliation: Shopify available equals proposed quantity (#{available})."
        )
        # ponytail: batch stays needs_reconciliation; row outcome is source of truth
        batch&.update!(
          error_message: "Reconciled as likely_applied; available=#{available}."
        )
        :resolved
      elsif available == row.preview_available_quantity
        # Soft: not terminal failed — stock may have moved back after a successful write.
        row.update!(
          apply_outcome: "needs_reconciliation",
          apply_reason: "Reconciliation: available still equals preview (#{available}); write appears not applied, but not proven. Build a fresh preview."
        )
        batch&.update!(
          error_message: "Reconciliation unresolved; available still equals preview #{available}."
        )
        :unresolved
      else
        row.update!(
          apply_outcome: "needs_reconciliation",
          apply_reason: "Reconciliation: available=#{available} matches neither preview=#{row.preview_available_quantity} nor proposed=#{row.proposed_quantity}. Build a fresh preview."
        )
        batch&.update!(
          error_message: "Reconciliation unresolved; available=#{available}."
        )
        :unresolved
      end
    end

    # Reuses eligibility GraphQL read; never replaces preview_available_quantity.
    def current_available(row)
      result = @checker.read_available(row.inventory_item_gid)
      return nil unless result[:ok]

      Integer(result[:available])
    rescue StandardError => e
      Rails.logger.error("[Reconciler] read failed row=#{row.id}: #{e.class}: #{e.message}")
      nil
    end

    def refresh_sync_log!
      sync_log = @import.sync_logs.order(created_at: :desc).first
      return if sync_log.blank?

      rows = @import.import_rows.reload
      counts = {
        "attempted" => rows.where.not(apply_outcome: nil).count,
        "applied" => rows.where(apply_outcome: "applied").count,
        "conflict" => rows.where(apply_outcome: "conflict").count,
        "failed" => rows.where(apply_outcome: "failed").count,
        "skipped" => rows.where(apply_outcome: "skipped").count,
        "likely_applied" => rows.where(apply_outcome: "likely_applied").count,
        "needs_reconciliation" => rows.where(apply_outcome: "needs_reconciliation").count,
        "not_attempted" => rows.eligible.count
      }

      rows.where(apply_outcome: %w[likely_applied failed needs_reconciliation]).find_each do |row|
        log_row = sync_log.sync_log_rows.find_or_initialize_by(row_number: row.row_number)
        log_row.assign_attributes(
          import_row: row,
          original_sku: row.original_sku,
          original_quantity: row.original_quantity,
          status: row.apply_outcome,
          reason: row.apply_reason.presence || row.reason,
          variant_gid: row.variant_gid
        )
        log_row.save!
      end

      sync_log.update!(counts: counts)
    end

    def update_import_banner!(reconciled, unresolved)
      message = if unresolved.zero? && reconciled.positive?
        "Reconciliation finished (#{reconciled} row(s) resolved). Build a fresh preview before applying again."
      elsif reconciled.positive?
        "Reconciliation updated #{reconciled} row(s); #{unresolved} still uncertain. Build a fresh preview before applying again."
      else
        "Reconciliation could not fully resolve uncertain rows. Build a fresh preview before applying again."
      end

      # Atomic: only stamp banner while still in needs_reconciliation.
      updated = Import.where(id: @import.id, state: "needs_reconciliation").update_all(
        error_message: message,
        last_user_activity_at: Time.current,
        updated_at: Time.current
      )
      @import.reload if updated == 1
    end

    def failure(message)
      Result.new(success?: false, reconciled: 0, unresolved: 0, error: message)
    end
  end
end
