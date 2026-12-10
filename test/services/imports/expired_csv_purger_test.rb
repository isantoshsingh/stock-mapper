# frozen_string_literal: true

require "test_helper"

class Imports::ExpiredCsvPurgerTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "applied",
      headers: [ "SKU", "Quantity" ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      sample_rows: [ [ "A", "1" ] ],
      last_user_activity_at: 40.days.ago,
      byte_size: 12,
      content_type: "text/csv"
    )
    @import.source_file.attach(
      io: StringIO.new("SKU,Quantity\nA,1\n"),
      filename: "old.csv",
      content_type: "text/csv"
    )
    @import.import_rows.create!(
      shop: @shop,
      row_number: 1,
      original_sku: "A",
      original_quantity: "1",
      normalized_sku: "a",
      status: "matched",
      proposed_quantity: 1
    )
    @sync_log = @import.sync_logs.create!(
      shop: @shop,
      supplier_name: "Acme",
      api_version: "2026-10",
      location_gid: "gid://shopify/Location/1",
      location_name: "Main",
      normalization_rules: {},
      counts: { "applied" => 1 },
      started_at: 40.days.ago,
      finished_at: 40.days.ago
    )
  end

  test "purges csv and staged rows but keeps import and sync log" do
    purged = Imports::ExpiredCsvPurger.new.call

    assert_equal 1, purged
    @import.reload
    assert_not @import.source_file.attached?
    assert_equal 0, @import.import_rows.count
    assert_equal [], @import.sample_rows
    assert_nil @import.byte_size
    assert SyncLog.exists?(@sync_log.id)
  end

  test "skips imports still within retention window" do
    @import.update!(last_user_activity_at: 10.days.ago)

    assert_equal 0, Imports::ExpiredCsvPurger.new.call
    assert @import.reload.source_file.attached?
    assert_equal 1, @import.import_rows.count
  end

  test "uses created_at when last_user_activity_at is nil" do
    @import.update_columns(last_user_activity_at: nil, created_at: 40.days.ago, updated_at: 40.days.ago)

    assert_equal 1, Imports::ExpiredCsvPurger.new.call
    assert_not @import.reload.source_file.attached?
  end

  test "respects as_of boundary around CSV_RETENTION" do
    anchor = 20.days.ago
    @import.update!(last_user_activity_at: anchor)

    assert_equal 0, Imports::ExpiredCsvPurger.new(as_of: anchor + 29.days).call
    assert @import.reload.source_file.attached?

    assert_equal 1, Imports::ExpiredCsvPurger.new(as_of: anchor + 31.days).call
    assert_not @import.reload.source_file.attached?
  end

  test "does not purge when activity is refreshed before delete" do
    @import.update!(last_user_activity_at: Time.current)

    assert_equal 0, Imports::ExpiredCsvPurger.new.call
    assert @import.reload.source_file.attached?
    assert_equal 1, @import.import_rows.count
  end

  test "is idempotent and still runs for uninstalled shops" do
    @shop.mark_uninstalled!

    assert_equal 1, Imports::ExpiredCsvPurger.new.call
    assert_equal 0, Imports::ExpiredCsvPurger.new.call
    assert_not @import.reload.source_file.attached?
  end
end
