# frozen_string_literal: true

require "test_helper"

class Imports::MappingApplierTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "awaiting_mapping",
      headers: ["SKU", "Quantity"],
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
end
