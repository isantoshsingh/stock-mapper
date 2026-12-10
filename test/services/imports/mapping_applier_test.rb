# frozen_string_literal: true

require "test_helper"

class Imports::MappingApplierTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "awaiting_mapping",
      headers: [ "SKU", "Quantity" ],
      has_header: true,
      encoding: "UTF-8",
      delimiter: ",",
      original_filename: "a.csv",
      last_user_activity_at: Time.current
    )
  end

  test "persists supplier mapping and marks import mapped" do
    result = Imports::MappingApplier.new(
      @import,
      supplier_name: "Supplier A",
      sku_column: "SKU",
      quantity_column: "Quantity"
    ).call

    assert result.success?, result.error
    @import.reload
    assert_equal "mapped", @import.state
    assert_equal "Supplier A", @import.supplier_name
    assert @import.supplier_mapping.present?
  end

  test "rejects identical columns" do
    result = Imports::MappingApplier.new(
      @import,
      supplier_name: "Supplier A",
      sku_column: "SKU",
      quantity_column: "SKU"
    ).call

    assert_not result.success?
  end

  test "coerces nil normalization flags to false" do
    result = Imports::MappingApplier.new(
      @import,
      supplier_name: "Supplier A",
      sku_column: "SKU",
      quantity_column: "Quantity",
      strip_leading_zeros: nil,
      strip_dashes: nil
    ).call

    assert result.success?, result.error
    @import.reload
    assert_equal false, @import.strip_leading_zeros
    assert_equal false, @import.strip_dashes
    assert_equal false, @import.supplier_mapping.strip_leading_zeros
    assert_equal false, @import.supplier_mapping.strip_dashes
  end

  test "allows remapping from preview_ready" do
    @import.update!(state: "preview_ready", sku_column: "SKU", quantity_column: "Quantity")
    result = Imports::MappingApplier.new(
      @import,
      supplier_name: "Supplier B",
      sku_column: "SKU",
      quantity_column: "Quantity",
      strip_leading_zeros: false,
      strip_dashes: true
    ).call

    assert result.success?, result.error
    assert_equal "mapped", @import.reload.state
    assert_equal true, @import.strip_dashes
  end

  test "duplicate header names can be selected by index" do
    @import.update!(headers: [ "SKU", "Qty", "Qty" ])
    result = Imports::MappingApplier.new(
      @import,
      supplier_name: "Dup Qty",
      sku_column_index: 0,
      quantity_column_index: 2
    ).call

    assert result.success?, result.error
    @import.reload
    assert_equal 0, @import.sku_column_index
    assert_equal 2, @import.quantity_column_index
    assert_equal "Qty", @import.quantity_column
    assert_equal 2, @import.supplier_mapping.quantity_column_index
  end

  test "rejects identical column indexes" do
    @import.update!(headers: [ "SKU", "Qty", "Qty" ])
    result = Imports::MappingApplier.new(
      @import,
      supplier_name: "Dup Qty",
      sku_column_index: 1,
      quantity_column_index: 1
    ).call

    assert_not result.success?
  end
end
