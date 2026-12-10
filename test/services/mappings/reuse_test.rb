# frozen_string_literal: true

require "test_helper"

class Mappings::ReuseTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    @headers = [ "SKU", "Quantity" ]
    @fingerprint = Mappings::Fingerprint.call(headers: @headers, has_header: true)
  end

  test "selects the most recently updated mapping deterministically" do
    older = @shop.supplier_mappings.create!(
      name: "Older",
      fingerprint: @fingerprint,
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true,
      updated_at: 2.days.ago
    )
    newer = @shop.supplier_mappings.create!(
      name: "Newer",
      fingerprint: @fingerprint,
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true,
      updated_at: 1.hour.ago
    )

    chosen = Mappings::Reuse.find_for(@shop, fingerprint: @fingerprint, headers: @headers)
    assert_equal newer.id, chosen.id
    assert_not_equal older.id, chosen.id
  end

  test "creator reuses the deterministic mapping when fingerprints collide" do
    @shop.supplier_mappings.create!(
      name: "Older",
      fingerprint: @fingerprint,
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true,
      updated_at: 2.days.ago
    )
    newer = @shop.supplier_mappings.create!(
      name: "Newer",
      fingerprint: @fingerprint,
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true,
      updated_at: 1.hour.ago
    )

    result = Imports::Creator.new(@shop, uploaded_file: uploaded_file("SKU,Quantity\nA,1\n", "clean.csv")).call
    assert result.success?
    assert_equal "mapped", result.import.state
    assert_equal newer.name, result.import.supplier_name
  end

  test "reuses indexed mapping for duplicate header positions" do
    headers = [ "SKU", "Qty", "Qty" ]
    fingerprint = Mappings::Fingerprint.call(headers: headers, has_header: true)
    mapping = @shop.supplier_mappings.create!(
      name: "Dup",
      fingerprint: fingerprint,
      sku_column: "SKU",
      quantity_column: "Qty",
      sku_column_index: 0,
      quantity_column_index: 2,
      has_header: true
    )

    chosen = Mappings::Reuse.find_for(@shop, fingerprint: fingerprint, headers: headers)
    assert_equal mapping.id, chosen.id
  end

  test "rejects indexed mapping when header labels at positions drift" do
    headers = [ "SKU", "Qty", "Qty" ]
    fingerprint = Mappings::Fingerprint.call(headers: headers, has_header: true)
    @shop.supplier_mappings.create!(
      name: "Dup",
      fingerprint: fingerprint,
      sku_column: "SKU",
      quantity_column: "On Hand",
      sku_column_index: 0,
      quantity_column_index: 2,
      has_header: true
    )

    assert_nil Mappings::Reuse.find_for(@shop, fingerprint: fingerprint, headers: headers)
  end

  test "indexed reuse allows fingerprint-normalized label differences" do
    headers = [ "sku", "Qty", "qty" ]
    fingerprint = Mappings::Fingerprint.call(headers: headers, has_header: true)
    mapping = @shop.supplier_mappings.create!(
      name: "Norm",
      fingerprint: fingerprint,
      sku_column: "SKU",
      quantity_column: "Qty",
      sku_column_index: 0,
      quantity_column_index: 2,
      has_header: true
    )

    chosen = Mappings::Reuse.find_for(@shop, fingerprint: fingerprint, headers: headers)
    assert_equal mapping.id, chosen.id
  end
end
