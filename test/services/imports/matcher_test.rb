# frozen_string_literal: true

require "test_helper"

class Imports::MatcherTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "matching",
      headers: [ "SKU", "Quantity" ],
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true,
      encoding: "UTF-8",
      delimiter: ",",
      normalization_fingerprint: "fp"
    )
    @refresh = @shop.sku_index_refreshes.create!(
      normalization_fingerprint: "fp",
      status: "complete",
      variant_count: 2,
      refreshed_at: Time.current
    )
    @import.update!(sku_index_refresh: @refresh)
  end

  test "marks unmatched ambiguous and matched correctly" do
    @shop.shop_variant_skus.create!(
      sku_index_refresh: @refresh,
      variant_gid: "gid://shopify/ProductVariant/1",
      inventory_item_gid: "gid://shopify/InventoryItem/1",
      raw_sku: "AAA",
      normalized_key: "aaa",
      normalization_fingerprint: "fp",
      variant_title: "Default",
      product_title: "Widget"
    )
    @shop.shop_variant_skus.create!(
      sku_index_refresh: @refresh,
      variant_gid: "gid://shopify/ProductVariant/2",
      inventory_item_gid: "gid://shopify/InventoryItem/2",
      raw_sku: "DUP",
      normalized_key: "dup",
      normalization_fingerprint: "fp"
    )
    @shop.shop_variant_skus.create!(
      sku_index_refresh: @refresh,
      variant_gid: "gid://shopify/ProductVariant/3",
      inventory_item_gid: "gid://shopify/InventoryItem/3",
      raw_sku: "dup-2",
      normalized_key: "dup",
      normalization_fingerprint: "fp"
    )

    @import.import_rows.create!(shop: @shop, row_number: 1, original_sku: "AAA", original_quantity: "1", normalized_sku: "aaa", status: "matched", proposed_quantity: 1)
    @import.import_rows.create!(shop: @shop, row_number: 2, original_sku: "ZZZ", original_quantity: "1", normalized_sku: "zzz", status: "matched", proposed_quantity: 1)
    @import.import_rows.create!(shop: @shop, row_number: 3, original_sku: "DUP", original_quantity: "1", normalized_sku: "dup", status: "matched", proposed_quantity: 1)

    Imports::Matcher.new(@import, refresh: @refresh).call

    matched = @import.import_rows.find_by(row_number: 1)
    assert_equal "matched", matched.status
    assert_equal "gid://shopify/ProductVariant/1", matched.variant_gid
    assert_equal "Widget", matched.product_title
    assert_equal "unmatched", @import.import_rows.find_by(row_number: 2).status
    assert_equal "ambiguous", @import.import_rows.find_by(row_number: 3).status
  end

  test "duplicate csv normalized skus are all ambiguous" do
    @import.import_rows.create!(shop: @shop, row_number: 1, original_sku: "A", original_quantity: "1", normalized_sku: "a", status: "matched", proposed_quantity: 1)
    @import.import_rows.create!(shop: @shop, row_number: 2, original_sku: "a", original_quantity: "2", normalized_sku: "a", status: "matched", proposed_quantity: 2)

    Imports::Matcher.new(@import, refresh: @refresh).call

    assert @import.import_rows.all? { |row| row.status == "ambiguous" }
  end

  test "incomplete refresh fails closed" do
    @refresh.update!(status: "pending")
    assert_raises(Imports::Matcher::Error) do
      Imports::Matcher.new(@import, refresh: @refresh).call
    end
  end

  test "fingerprint mismatch fails closed" do
    @refresh.update!(normalization_fingerprint: "other")
    assert_raises(Imports::Matcher::Error) do
      Imports::Matcher.new(@import, refresh: @refresh).call
    end
  end

  test "blank normalized sku rows become unmatched" do
    @import.import_rows.create!(
      shop: @shop,
      row_number: 1,
      original_sku: "-",
      original_quantity: "1",
      normalized_sku: "",
      status: "matched",
      proposed_quantity: 1
    )
    @import.import_rows.create!(
      shop: @shop,
      row_number: 2,
      original_sku: "--",
      original_quantity: "2",
      normalized_sku: "",
      status: "matched",
      proposed_quantity: 2
    )

    Imports::Matcher.new(@import, refresh: @refresh).call

    rows = @import.import_rows.order(:row_number)
    assert rows.all? { |row| row.status == "unmatched" }
    assert_equal "No Shopify variant matches this SKU.", rows.first.reason
  end

  test "queries index only for CSV keys and ignores noise variants" do
    @shop.shop_variant_skus.create!(
      sku_index_refresh: @refresh,
      variant_gid: "gid://shopify/ProductVariant/1",
      inventory_item_gid: "gid://shopify/InventoryItem/1",
      raw_sku: "AAA",
      normalized_key: "aaa",
      normalization_fingerprint: "fp"
    )
    50.times do |i|
      @shop.shop_variant_skus.create!(
        sku_index_refresh: @refresh,
        variant_gid: "gid://shopify/ProductVariant/#{1000 + i}",
        inventory_item_gid: "gid://shopify/InventoryItem/#{1000 + i}",
        raw_sku: "NOISE#{i}",
        normalized_key: "noise#{i}",
        normalization_fingerprint: "fp"
      )
    end

    @import.import_rows.create!(
      shop: @shop,
      row_number: 1,
      original_sku: "AAA",
      original_quantity: "1",
      normalized_sku: "aaa",
      status: "matched",
      proposed_quantity: 1
    )

    sku_sql = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql].to_s
      sku_sql << sql if sql.include?("shop_variant_skus") && sql.match?(/SELECT/i)
    end

    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      Imports::Matcher.new(@import, refresh: @refresh).call
    end

    assert_equal "matched", @import.import_rows.find_by(row_number: 1).status
    assert sku_sql.any? { |sql| sql.match?(/normalized_key/i) }, "expected keyed shop_variant_skus query"
    refute sku_sql.any? { |sql| sql.include?("noise0") && !sql.include?("aaa") },
      "noise keys should not drive a full-index load"
  end
end
