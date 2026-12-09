# frozen_string_literal: true

require "test_helper"

class Inventory::ReconcilerTest < ActiveSupport::TestCase
  class AvailableClient
    def initialize(quantity)
      @quantity = quantity
    end

    def query(query:, variables:)
      {
        "data" => {
          "inventoryItem" => {
            "id" => variables[:id],
            "tracked" => true,
            "inventoryLevel" => {
              "id" => "lvl",
              "quantities" => [ { "name" => "available", "quantity" => @quantity } ]
            }
          }
        }
      }
    end
  end

  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "needs_reconciliation",
      headers: [ "SKU", "Quantity" ],
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true,
      encoding: "UTF-8",
      delimiter: ",",
      supplier_name: "Acme",
      preview_built_at: Time.current,
      preview_location_gid: "gid://shopify/Location/1",
      preview_location_name: "Main Warehouse",
      eligible_count: 1,
      apply_confirmed_at: Time.current,
      error_message: "Apply halted"
    )
    @row = @import.import_rows.create!(
      shop: @shop,
      row_number: 1,
      original_sku: "SKU1",
      original_quantity: "9",
      normalized_sku: "sku1",
      status: "matched",
      inventory_item_gid: "gid://shopify/InventoryItem/10",
      variant_gid: "gid://shopify/ProductVariant/10",
      preview_available_quantity: 3,
      proposed_quantity: 9,
      apply_outcome: "needs_reconciliation",
      apply_reason: "Retry window exceeded"
    )
    @sync_log = @import.sync_logs.create!(
      shop: @shop,
      supplier_name: "Acme",
      api_version: "2026-10",
      location_gid: @import.preview_location_gid,
      location_name: @import.preview_location_name,
      normalization_rules: {},
      counts: {},
      started_at: Time.current,
      finished_at: Time.current
    )
    @batch = @sync_log.sync_batches.create!(
      shop: @shop,
      import: @import,
      import_row: @row,
      batch_sequence: 1,
      idempotency_key: SecureRandom.uuid,
      reference_document_uri: "gid://stock-mapper/SyncBatch/pending",
      api_version: "2026-10",
      payload: {
        "name" => "available",
        "quantities" => [
          {
            "inventoryItemId" => @row.inventory_item_gid,
            "locationId" => @import.preview_location_gid,
            "quantity" => 9,
            "changeFromQuantity" => 3
          }
        ]
      },
      state: "needs_reconciliation",
      attempts: 1,
      first_sent_at: Time.current
    )
    @row.update!(sync_batch: @batch)
    @original_key = @batch.idempotency_key
    @original_payload = @batch.payload.deep_dup
  end

  test "marks likely_applied when Shopify available equals proposed" do
    result = Inventory::Reconciler.new(@import, eligibility_client: AvailableClient.new(9)).call

    assert result.success?, result.error
    assert_equal 1, result.reconciled
    assert_equal 0, result.unresolved
    assert_equal "likely_applied", @row.reload.apply_outcome
    assert_match(/equals proposed/i, @row.apply_reason)
    assert_equal "needs_reconciliation", @import.reload.state
    assert_not @import.can_apply?
    assert_equal @original_key, @batch.reload.idempotency_key
    assert_equal @original_payload, @batch.payload
    assert_equal 1, @sync_log.reload.counts["likely_applied"]
  end

  test "marks failed when available still equals preview" do
    result = Inventory::Reconciler.new(@import, eligibility_client: AvailableClient.new(3)).call

    assert result.success?, result.error
    assert_equal "failed", @row.reload.apply_outcome
    assert_match(/did not apply/i, @row.apply_reason)
    assert_equal @original_key, @batch.reload.idempotency_key
    assert_equal @original_payload, @batch.payload
  end

  test "leaves needs_reconciliation when available matches neither" do
    result = Inventory::Reconciler.new(@import, eligibility_client: AvailableClient.new(7)).call

    assert result.success?, result.error
    assert_equal 0, result.reconciled
    assert_equal 1, result.unresolved
    assert_equal "needs_reconciliation", @row.reload.apply_outcome
    assert_match(/matches neither/i, @row.apply_reason)
    assert_equal @original_key, @batch.reload.idempotency_key
  end

  test "skips reconciliation when shop is uninstalled" do
    @shop.mark_uninstalled!

    result = Inventory::Reconciler.new(@import.reload, eligibility_client: AvailableClient.new(9)).call

    assert_not result.success?
    assert_match(/uninstalled/i, result.error)
    assert_equal "needs_reconciliation", @row.reload.apply_outcome
  end

  test "does not touch abandoned uninstall batches" do
    @batch.update!(state: "needs_reconciliation_abandoned")

    result = Inventory::Reconciler.new(@import, eligibility_client: AvailableClient.new(9)).call

    assert result.success?, result.error
    assert_equal "needs_reconciliation", @row.reload.apply_outcome
    assert_match(/abandoned on uninstall/i, @row.apply_reason)
  end
end
