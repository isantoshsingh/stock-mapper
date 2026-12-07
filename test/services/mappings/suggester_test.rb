# frozen_string_literal: true

require "test_helper"

class Mappings::SuggesterTest < ActiveSupport::TestCase
  test "suggests sku and quantity from aliases with high confidence" do
    result = Mappings::Suggester.new(
      headers: [ "SKU", "Price", "Quantity" ],
      has_header: true
    ).call

    assert_equal "SKU", result.sku_column
    assert_equal "Quantity", result.quantity_column
    assert_equal "high", result.confidence
    assert_equal false, result.requires_confirmation
  end

  test "messy headers map via aliases" do
    result = Mappings::Suggester.new(
      headers: [ "Supplier Article No.", "Available Qty", "Wholesale Price" ],
      has_header: true
    ).call

    assert_equal "Supplier Article No.", result.sku_column
    assert_equal "Available Qty", result.quantity_column
  end

  test "headerless requires confirmation" do
    result = Mappings::Suggester.new(
      headers: [ "Column A", "Column B" ],
      has_header: false
    ).call

    assert_equal true, result.requires_confirmation
  end
end
