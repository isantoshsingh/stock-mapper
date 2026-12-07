# frozen_string_literal: true

require "test_helper"

class ImportTest < ActiveSupport::TestCase
  test "rejects supplier mapping from another shop" do
    shop = shops(:one)
    other = Shop.create!(shopify_domain: "other.myshopify.com", shopify_token: "x", access_scopes: "")
    mapping = other.supplier_mappings.create!(
      name: "X",
      fingerprint: "abc",
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true
    )

    import = shop.imports.new(
      state: "mapped",
      supplier_mapping: mapping,
      headers: [ "SKU", "Quantity" ]
    )

    assert_not import.valid?
    assert_includes import.errors[:supplier_mapping], "must belong to the same shop"
  end
end
