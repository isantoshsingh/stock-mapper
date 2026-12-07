# frozen_string_literal: true

require "test_helper"

class Inventory::ApplyJobTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "applying",
      headers: [ "SKU", "Quantity" ],
      sku_column: "SKU",
      quantity_column: "Quantity",
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      preview_built_at: Time.current,
      preview_location_gid: "gid://shopify/Location/1",
      preview_location_name: "Main Warehouse",
      eligible_count: 1,
      apply_confirmed_at: Time.current
    )
    @import.import_rows.create!(
      shop: @shop,
      row_number: 1,
      original_sku: "SKU1",
      original_quantity: "1",
      normalized_sku: "sku1",
      status: "matched",
      inventory_item_gid: "gid://shopify/InventoryItem/10",
      variant_gid: "gid://shopify/ProductVariant/10",
      preview_available_quantity: 0,
      proposed_quantity: 1
    )
    ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] = "1"
  end

  teardown do
    ENV.delete("STOCK_MAPPER_APPLY_NO_SLEEP")
  end

  test "duplicate delivery does not start a second runner while lock held" do
    calls = 0
    Inventory::ApplyRunner.any_instance.stubs(:call).with do
      calls += 1
      sleep 0.05 if calls == 1
      true
    end.returns(Inventory::ApplyRunner::Result.new(success?: true, sync_log: nil, error: nil))

    t1 = Thread.new { Inventory::ApplyJob.perform_now(@import.id) }
    sleep 0.01
    Inventory::ApplyJob.perform_now(@import.id)
    t1.join

    assert_equal 1, calls
  ensure
    Inventory::ApplyRunner.any_instance.unstub(:call)
  end

  test "claim_apply_job is exclusive" do
    first = @import.claim_apply_job!
    second = @import.claim_apply_job!
    assert_not_nil first
    assert_nil second
    @import.release_apply_job_claim!(first)
    assert_not_nil @import.reload.claim_apply_job!
  end
end
