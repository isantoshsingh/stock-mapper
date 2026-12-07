# frozen_string_literal: true

require "test_helper"

class ImportDestroyTest < ActiveSupport::TestCase
  test "destroying an import with sync batches succeeds" do
    shop = shops(:one)
    import = shop.imports.create!(
      state: "applied",
      headers: [ "SKU", "Quantity" ],
      sku_column: "SKU",
      quantity_column: "Quantity",
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      preview_built_at: Time.current,
      preview_location_gid: "gid://shopify/Location/1",
      preview_location_name: "Main Warehouse",
      eligible_count: 1
    )
    row = import.import_rows.create!(
      shop: shop,
      row_number: 1,
      original_sku: "SKU1",
      original_quantity: "1",
      normalized_sku: "sku1",
      status: "matched",
      proposed_quantity: 1,
      preview_available_quantity: 0
    )
    sync_log = import.sync_logs.create!(
      shop: shop,
      supplier_name: "Acme",
      api_version: "2026-10",
      location_gid: import.preview_location_gid,
      location_name: import.preview_location_name,
      normalization_rules: {},
      counts: {},
      started_at: Time.current,
      finished_at: Time.current
    )
    sync_log.sync_batches.create!(
      shop: shop,
      import: import,
      import_row: row,
      batch_sequence: 1,
      idempotency_key: SecureRandom.uuid,
      reference_document_uri: "gid://stock-mapper/SyncBatch/x",
      api_version: "2026-10",
      payload: {},
      state: "succeeded"
    )
    sync_log.sync_log_rows.create!(
      import_row: row,
      row_number: 1,
      original_sku: "SKU1",
      original_quantity: "1",
      status: "applied"
    )

    assert_difference("Import.count", -1) do
      assert_difference("SyncBatch.count", -1) do
        import.destroy!
      end
    end
  end

  test "claim_applying is atomic" do
    shop = shops(:one)
    import = shop.imports.create!(
      state: "preview_ready",
      headers: [ "SKU" ],
      sku_column: "SKU",
      quantity_column: "Quantity",
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      preview_built_at: Time.current,
      preview_location_gid: shop.setting.location_gid,
      preview_location_name: shop.setting.location_name,
      eligible_count: 1
    )

    assert import.claim_applying!
    assert_equal "applying", import.reload.state
    assert_not import.claim_applying!
  end
end
