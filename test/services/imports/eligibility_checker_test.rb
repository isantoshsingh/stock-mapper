# frozen_string_literal: true

require "test_helper"

class Imports::EligibilityCheckerTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "applying",
      headers: [ "SKU", "Quantity" ],
      sku_column: "SKU",
      quantity_column: "Quantity",
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true
    )
    @row = @import.import_rows.create!(
      shop: @shop,
      row_number: 1,
      original_sku: "A",
      original_quantity: "1",
      normalized_sku: "a",
      status: "matched",
      inventory_item_gid: "gid://shopify/InventoryItem/1",
      preview_available_quantity: 3,
      proposed_quantity: 1
    )
    ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] = "1"
  end

  teardown do
    ENV.delete("STOCK_MAPPER_APPLY_NO_SLEEP")
  end

  test "apply recheck raises on exhausted throttle instead of skipping" do
    client = Object.new
    def client.query(query:, variables:)
      { "errors" => [ { "message" => "Throttled", "extensions" => { "code" => "THROTTLED" } } ] }
    end

    checker = Imports::EligibilityChecker.new(
      @import,
      location_gid: "gid://shopify/Location/1",
      client: client
    )

    assert_raises(Imports::EligibilityChecker::TransientError) { checker.recheck_row!(@row) }
    assert_nil @row.reload.apply_outcome
  end

  test "apply recheck skips confirmed ineligibility" do
    client = Object.new
    def client.query(query:, variables:)
      { "data" => { "inventoryItem" => { "id" => variables[:id], "tracked" => false } } }
    end

    checker = Imports::EligibilityChecker.new(
      @import,
      location_gid: "gid://shopify/Location/1",
      client: client
    )

    assert_not checker.recheck_row!(@row)
    assert_equal "skipped", @row.reload.apply_outcome
  end
end
