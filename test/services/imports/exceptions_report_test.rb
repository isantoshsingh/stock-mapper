# frozen_string_literal: true

require "test_helper"

class Imports::ExceptionsReportTest < ActiveSupport::TestCase
  test "includes exception rows and escapes formula injection" do
    shop = shops(:one)
    import = shop.imports.create!(state: "applied", headers: [ "SKU", "Quantity" ], encoding: "UTF-8", delimiter: ",")
    import.import_rows.create!(
      shop: shop,
      row_number: 1,
      original_sku: "=cmd",
      original_quantity: "+1",
      normalized_sku: "cmd",
      status: "unmatched",
      reason: "No Shopify variant matches this SKU."
    )
    import.import_rows.create!(
      shop: shop,
      row_number: 2,
      original_sku: "OK",
      original_quantity: "1",
      normalized_sku: "ok",
      status: "matched",
      proposed_quantity: 1,
      preview_available_quantity: 1,
      apply_outcome: "applied"
    )

    csv = Imports::ExceptionsReport.new(import).call
    assert_includes csv, "'=cmd"
    assert_includes csv, "'+1"
    assert_includes csv, "unmatched"
    refute_includes csv, "\nOK,"
  end
end
