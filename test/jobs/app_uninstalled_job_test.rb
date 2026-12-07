# frozen_string_literal: true

require "test_helper"

class AppUninstalledJobTest < ActiveSupport::TestCase
  test "marks shop uninstalled and keeps analytics row" do
    shop = shops(:one)
    import = shop.imports.create!(
      state: "applying",
      headers: [ "SKU" ],
      sku_column: "SKU",
      quantity_column: "Quantity",
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      apply_confirmed_at: Time.current
    )
    row = import.import_rows.create!(
      shop: shop,
      row_number: 1,
      original_sku: "A",
      original_quantity: "1",
      normalized_sku: "a",
      status: "matched",
      proposed_quantity: 1,
      preview_available_quantity: 0
    )
    sync_log = import.sync_logs.create!(
      shop: shop,
      supplier_name: "Acme",
      api_version: "2026-10",
      location_gid: "gid://shopify/Location/1",
      location_name: "Main",
      normalization_rules: {},
      counts: {},
      started_at: Time.current
    )
    batch = sync_log.sync_batches.create!(
      shop: shop,
      import: import,
      import_row: row,
      batch_sequence: 1,
      idempotency_key: SecureRandom.uuid,
      reference_document_uri: "gid://stock-mapper/SyncBatch/1",
      api_version: "2026-10",
      payload: {},
      state: "sending",
      attempts: 1,
      first_sent_at: Time.current
    )

    assert_no_difference("Shop.count") do
      AppUninstalledJob.perform_now(
        topic: "app/uninstalled",
        shop_domain: shop.shopify_domain,
        webhook: {}
      )
    end

    shop.reload
    assert shop.uninstalled?
    assert_equal "", shop.shopify_token
    assert_equal "needs_reconciliation_abandoned", batch.reload.state
    assert_equal "needs_reconciliation", import.reload.state
    assert_not import.can_apply?
    assert Import.exists?(import.id)
  end

  test "reinstall clears uninstalled_at when token is restored" do
    shop = shops(:one)
    shop.mark_uninstalled!
    assert shop.uninstalled?

    shop.update!(shopify_token: "new-offline-token")
    assert_nil shop.reload.uninstalled_at
  end

  test "retrieve_by_shopify_domain returns nil while uninstalled with blank token" do
    shop = shops(:one)
    shop.mark_uninstalled!
    assert_nil Shop.retrieve_by_shopify_domain(shop.shopify_domain)

    shop.update!(shopify_token: "new-offline-token")
    session = Shop.retrieve_by_shopify_domain(shop.shopify_domain)
    assert_not_nil session
    assert_equal "new-offline-token", session.access_token
  end
end
