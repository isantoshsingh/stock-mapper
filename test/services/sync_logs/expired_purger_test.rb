# frozen_string_literal: true

require "test_helper"

class SyncLogs::ExpiredPurgerTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "applied",
      headers: [ "SKU", "Quantity" ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true
    )
    @old_log = @import.sync_logs.create!(
      shop: @shop,
      api_version: "2026-10",
      location_gid: "gid://shopify/Location/1",
      location_name: "Main",
      normalization_rules: {},
      counts: {},
      started_at: 13.months.ago,
      finished_at: 13.months.ago,
      created_at: 13.months.ago
    )
    @old_log.sync_log_rows.create!(
      row_number: 1,
      original_sku: "A",
      original_quantity: "1",
      status: "applied"
    )
    @old_log.sync_batches.create!(
      shop: @shop,
      import: @import,
      batch_sequence: 1,
      state: "succeeded",
      idempotency_key: "old-key-#{SecureRandom.hex(4)}",
      api_version: "2026-10",
      payload: {},
      reference_document_uri: "gid://stock-mapper/SyncBatch/#{SecureRandom.hex(4)}"
    )
    @import.update!(active_sync_log_id: @old_log.id)

    @fresh_log = @import.sync_logs.create!(
      shop: @shop,
      api_version: "2026-10",
      location_gid: "gid://shopify/Location/1",
      location_name: "Main",
      normalization_rules: {},
      counts: {},
      started_at: 1.month.ago,
      finished_at: 1.month.ago,
      created_at: 1.month.ago
    )
  end

  test "destroys expired sync logs and clears active pointer" do
    purged = SyncLogs::ExpiredPurger.new.call

    assert_equal 1, purged
    assert_not SyncLog.exists?(@old_log.id)
    assert_equal 0, SyncLogRow.where(sync_log_id: @old_log.id).count
    assert_equal 0, SyncBatch.where(sync_log_id: @old_log.id).count
    assert_nil @import.reload.active_sync_log_id
    assert SyncLog.exists?(@fresh_log.id)
  end

  test "is idempotent" do
    assert_equal 1, SyncLogs::ExpiredPurger.new.call
    assert_equal 0, SyncLogs::ExpiredPurger.new.call
  end

  test "still purges expired logs for uninstalled shops" do
    @shop.mark_uninstalled!

    assert_equal 1, SyncLogs::ExpiredPurger.new.call
    assert_not SyncLog.exists?(@old_log.id)
    assert SyncLog.exists?(@fresh_log.id)
  end
end
