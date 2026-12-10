# frozen_string_literal: true

module Inventory
  class ApplyRunner
    Result = Struct.new(:success?, :sync_log, :error, keyword_init: true)
    MAX_ATTEMPTS_PER_BATCH = 8
    class HaltForReconciliation < StandardError; end

    def initialize(import, mutation_client: nil, eligibility_client: nil, location_client: nil, token_refresher: nil, acting_user: nil)
      @import = import
      @shop = import.shop
      @mutation_client = mutation_client || MutationClient.new(@shop)
      @eligibility_client = eligibility_client
      @location_client = location_client
      @token_refresher = token_refresher
      @acting_user = acting_user.presence
      @sync_log = nil
      @halt_reconciliation = false
      @apply_aborted = false
      @auth_refresh_attempted = false
    end

    def call
      return abort_apply!("Import is not confirmed for apply.") unless @import.state == "applying"
      return abort_apply!("Location is not configured.") if @import.apply_blocked_without_location?
      return abort_apply!("Preview is missing.") if @import.preview_built_at.blank?
      return abort_apply!("Preview location no longer matches the selected location.") unless @import.preview_location_current?
      return abort_apply!("Import requires reconciliation before further writes.") if @import.needs_reconciliation?
      if @import.unresolved_apply_uncertainty?
        @halt_reconciliation = true
        return halt_import_for_reconciliation!
      end

      unless location_still_active?
        return abort_apply!("Selected location is no longer active for this shop.")
      end

      @sync_log = @import.sync_logs.create!(
        shop: @shop,
        supplier_name: @import.supplier_name,
        api_version: api_version,
        location_gid: @import.preview_location_gid,
        location_name: @import.preview_location_name,
        normalization_rules: @import.normalization_rules,
        counts: {},
        acting_user: @acting_user,
        started_at: Time.current
      )
      @import.update!(active_sync_log_id: @sync_log.id)

      sequence = @import.sync_batches.maximum(:batch_sequence).to_i
      @import.import_rows.eligible.find_each do |row|
        break if @halt_reconciliation || @apply_aborted

        sequence += 1
        process_row!(@sync_log, row, sequence)
      end

      finalize_log!(@sync_log)

      return Result.new(success?: false, sync_log: @sync_log&.reload, error: @import.reload.error_message) if @apply_aborted

      if @halt_reconciliation || @import.import_rows.where(apply_outcome: "needs_reconciliation").exists?
        return halt_import_for_reconciliation!
      end

      @import.update!(
        state: "applied",
        error_message: nil,
        last_user_activity_at: Time.current
      )

      Result.new(success?: true, sync_log: @sync_log.reload, error: nil)
    rescue HaltForReconciliation
      finalize_log!(@sync_log) if @sync_log
      halt_import_for_reconciliation!
    rescue StandardError => e
      finalize_log!(@sync_log) if @sync_log
      abort_apply!(merchant_safe_error(e), persist_raw: e.message)
    end

    private

    def api_version
      ShopifyApp.configuration.api_version
    end

    def location_still_active?
      locations = if @location_client
        @location_client.call
      else
        Locations::Fetcher.new(@shop).call
      end
      locations.any? { |loc| loc["id"] == @import.preview_location_gid && loc["isActive"] != false }
    rescue Locations::Fetcher::ShopifyQueryError
      false
    end

    def process_row!(sync_log, row, sequence)
      return if row.terminal_apply_outcome?
      return if @halt_reconciliation

      checker = Imports::EligibilityChecker.new(
        @import,
        location_gid: @import.preview_location_gid,
        client: @eligibility_client
      )
      unless checker.recheck_row!(row)
        return
      end

      batch = find_or_create_batch!(sync_log, row, sequence)
      send_with_retries!(batch, row)
    rescue Imports::EligibilityChecker::TransientError => e
      @apply_aborted = true
      abort_apply!(e.message)
    end

    def find_or_create_batch!(sync_log, row, sequence)
      existing = row.sync_batch
      if existing && existing.import_id == @import.id
        if %w[needs_reconciliation needs_reconciliation_abandoned].include?(existing.state)
          row.update!(
            apply_outcome: "needs_reconciliation",
            apply_reason: existing.error_message.presence || "Prior inventory write needs reconciliation."
          )
          raise HaltForReconciliation
        end

        unless existing.terminal?
          if existing.state == "sending"
            existing.update!(state: "unknown", error_message: "Recovered stuck sending batch for same-key retry.")
          end
          return existing
        end
      end

      input = {
        "name" => "available",
        "reason" => "correction",
        "referenceDocumentUri" => "gid://stock-mapper/SyncBatch/pending",
        "quantities" => [
          {
            "inventoryItemId" => row.inventory_item_gid,
            "locationId" => @import.preview_location_gid,
            "quantity" => row.proposed_quantity,
            "changeFromQuantity" => row.preview_available_quantity
          }
        ]
      }

      batch = sync_log.sync_batches.create!(
        shop: @shop,
        import: @import,
        import_row: row,
        batch_sequence: sequence,
        idempotency_key: SecureRandom.uuid,
        reference_document_uri: "gid://stock-mapper/SyncBatch/pending",
        api_version: api_version,
        payload: input,
        state: "pending"
      )

      uri = "gid://stock-mapper/SyncBatch/#{batch.id}"
      input = input.merge("referenceDocumentUri" => uri)
      batch.update!(payload: input, reference_document_uri: uri)
      row.update!(sync_batch: batch)
      batch
    end

    def send_with_retries!(batch, row)
      loop do
        break if @halt_reconciliation

        if batch.first_sent_at.present? && batch.retry_window_expired?
          mark_needs_reconciliation!(batch, row, "Retry window exceeded (2 hours).")
          break
        end

        claim = claim_sending!(batch)
        break unless claim

        batch.reload
        response = @mutation_client.call(input: batch.payload, idempotency_key: batch.idempotency_key)
        outcome = OutcomeClassifier.call(response)
        persist_attempt!(batch, response, outcome)

        case outcome.classification
        when :succeeded
          batch.update!(state: "succeeded")
          row.update!(apply_outcome: "applied", apply_reason: nil)
          break
        when :conflict
          batch.update!(state: "conflict", error_message: outcome.message)
          row.update!(apply_outcome: "conflict", apply_reason: outcome.message)
          break
        when :failed
          batch.update!(state: "failed", error_message: outcome.message)
          row.update!(apply_outcome: "failed", apply_reason: outcome.message)
          break
        when :needs_reconciliation
          mark_needs_reconciliation!(batch, row, outcome.message)
          break
        when :auth_refresh
          handle_auth_refresh!(batch, row, outcome)
          break if @halt_reconciliation || row.terminal_apply_outcome?
        when :transient, :unknown
          batch.update!(state: "unknown", error_message: outcome.message)
          if batch.attempts >= MAX_ATTEMPTS_PER_BATCH || batch.retry_window_expired?
            mark_needs_reconciliation!(batch, row, outcome.message)
            break
          end
          sleep_backoff(
            batch.attempts,
            outcome.classification,
            retry_after_seconds: outcome.retry_after_seconds
          )
        else
          mark_needs_reconciliation!(batch, row, outcome.message)
          break
        end
      end
    end

    def handle_auth_refresh!(batch, row, outcome)
      if @auth_refresh_attempted
        batch.update!(state: "failed", error_message: "Authentication refresh already attempted.")
        row.update!(
          apply_outcome: "failed",
          apply_reason: "Could not refresh Shopify access. Reopen the app in Admin and try again."
        )
        return
      end

      @auth_refresh_attempted = true
      begin
        refresh_shop_token!
      rescue StandardError => e
        Rails.logger.error("[ApplyRunner] token refresh failed: #{e.class}: #{e.message}")
        batch.update!(state: "failed", error_message: e.message)
        row.update!(
          apply_outcome: "failed",
          apply_reason: "Shopify authentication expired and could not be refreshed. Reopen the app in Admin."
        )
        return
      end

      # Same key + same payload retry once after refresh (no payload mutation).
      batch.update!(state: "unknown", error_message: outcome.message)
      sleep_backoff(batch.attempts, :auth_refresh) unless ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] == "1"
    end

    def refresh_shop_token!
      if @token_refresher
        @token_refresher.call(@shop)
        return
      end

      @shop.with_lock do
        @shop.reload
        raise "Shop has no refresh token." if @shop.refresh_token.blank?
        raise "Shop refresh token is expired." if @shop.refresh_token_expired?

        @shop.perform_token_refresh!
      end
    end

    def mark_needs_reconciliation!(batch, row, message)
      batch.update!(state: "needs_reconciliation", error_message: message)
      row.update!(apply_outcome: "needs_reconciliation", apply_reason: message)
      @halt_reconciliation = true
    end

    def halt_import_for_reconciliation!
      @import.update!(
        state: "needs_reconciliation",
        error_message: "Apply halted: at least one inventory write needs reconciliation. Build a fresh preview after resolving uncertainty before applying again.",
        last_user_activity_at: Time.current
      )
      enqueue_reconciliation! unless @shop.uninstalled?
      Result.new(
        success?: false,
        sync_log: @sync_log&.reload,
        error: @import.error_message
      )
    end

    def enqueue_reconciliation!
      Inventory::ReconcileJob.perform_later(@import.id)
    end

    def claim_sending!(batch)
      updated = SyncBatch.where(id: batch.id, state: %w[pending unknown]).update_all(
        state: "sending",
        attempts: batch.attempts + 1,
        first_sent_at: batch.first_sent_at || Time.current,
        last_attempt_at: Time.current,
        updated_at: Time.current
      )
      updated == 1
    end

    def persist_attempt!(batch, response, outcome)
      batch.update!(
        response_metadata: {
          "classification" => outcome.classification.to_s,
          "message" => outcome.message,
          "http_error" => response.http_error,
          "body" => response.body
        }.compact
      )
    end

    def sleep_backoff(attempts, classification, retry_after_seconds: nil)
      return if ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] == "1"

      base = if retry_after_seconds.present?
        Float(retry_after_seconds)
      elsif classification == :transient
        [ 0.5 * (2**(attempts - 1)), 30.0 ].min
      else
        [ 0.25 * (2**(attempts - 1)), 10.0 ].min
      end
      # Cap a single sleep so the 2-hour retry window can still be re-checked.
      base = [ [ base, 0.25 ].max, 60.0 ].min
      jitter = rand * base * 0.25
      sleep(base + jitter)
    end

    def finalize_log!(sync_log)
      return if sync_log.blank? || sync_log.finished_at.present?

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

      rows.find_each do |row|
        next if row.apply_outcome.blank? && !%w[unmatched ambiguous invalid].include?(row.status)

        status = row.apply_outcome.presence || row.status
        sync_log.sync_log_rows.find_or_create_by!(row_number: row.row_number) do |log_row|
          log_row.import_row = row
          log_row.original_sku = row.original_sku
          log_row.original_quantity = row.original_quantity
          log_row.status = status
          log_row.reason = row.apply_reason.presence || row.reason
          log_row.variant_gid = row.variant_gid
        end
      end

      sync_log.update!(counts: counts, finished_at: Time.current)
    end

    def abort_apply!(message, persist_raw: nil)
      if persist_raw.present?
        Rails.logger.error("[ApplyRunner] raw=#{persist_raw}")
      end
      if @import.state == "applying"
        @import.update!(
          state: "preview_ready",
          error_message: message,
          last_user_activity_at: Time.current
        )
      end
      Result.new(success?: false, sync_log: @sync_log, error: message)
    end

    def merchant_safe_error(error)
      case error
      when ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound
        error.message
      else
        Rails.logger.error("[ApplyRunner] #{error.class}: #{error.message}\n#{error.backtrace&.first(10)&.join("\n")}")
        "Apply failed unexpectedly. Retry apply to continue with the same idempotency keys where possible."
      end
    end
  end
end
