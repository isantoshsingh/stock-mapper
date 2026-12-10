# frozen_string_literal: true

require "test_helper"

class Imports::SyncLogReportTest < ActiveSupport::TestCase
  test "includes summary fields, rows, and escapes formula injection" do
    shop = shops(:one)
    import = shop.imports.create!(state: "applied", headers: [ "SKU", "Quantity" ], encoding: "UTF-8", delimiter: ",")
    sync_log = import.sync_logs.create!(
      shop: shop,
      supplier_name: "Acme",
      api_version: "2026-10",
      location_gid: "gid://shopify/Location/1",
      location_name: "Main",
      normalization_rules: { "strip_leading_zeros" => true },
      counts: { "applied" => 1, "failed" => 0 },
      acting_user: "12345",
      started_at: Time.utc(2026, 12, 10, 8, 0, 0),
      finished_at: Time.utc(2026, 12, 10, 8, 1, 0)
    )
    sync_log.sync_log_rows.create!(
      row_number: 1,
      original_sku: "=cmd",
      original_quantity: "+1",
      status: "applied",
      reason: "@ok",
      variant_gid: "gid://shopify/ProductVariant/9"
    )

    csv = Imports::SyncLogReport.new(sync_log).call

    assert_includes csv, "shop"
    assert_includes csv, shop.shopify_domain
    assert_includes csv, "acting_user"
    assert_includes csv, "12345"
    assert_includes csv, "2026-10"
    assert_includes csv, "Acme"
    assert_includes csv, "'=cmd"
    assert_includes csv, "'+1"
    assert_includes csv, "'@ok"
    assert_includes csv, "gid://shopify/ProductVariant/9"
    assert_includes csv, "row_number"
  end
end
