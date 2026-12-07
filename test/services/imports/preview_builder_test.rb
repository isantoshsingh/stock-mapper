# frozen_string_literal: true

require "test_helper"

class Imports::PreviewBuilderTest < ActiveSupport::TestCase
  class IndexClient
    def query(query:, variables:)
      {
        "data" => {
          "productVariants" => {
            "nodes" => [
              {
                "id" => "gid://shopify/ProductVariant/10",
                "sku" => "SKU1",
                "title" => "V1",
                "displayName" => "P1 - V1",
                "product" => { "title" => "P1" },
                "inventoryItem" => { "id" => "gid://shopify/InventoryItem/10" }
              }
            ],
            "pageInfo" => { "hasNextPage" => false }
          }
        }
      }
    end
  end

  class EligibilityClient
    def query(query:, variables:)
      {
        "data" => {
          "inventoryItem" => {
            "id" => variables[:id],
            "tracked" => true,
            "inventoryLevel" => {
              "id" => "gid://shopify/InventoryLevel/1",
              "quantities" => [ { "name" => "available", "quantity" => 7 } ]
            }
          }
        }
      }
    end
  end

  setup do
    @shop = shops(:one)
    file = uploaded_file("SKU,Quantity\nSKU1,5\nMISSING,2\n", "gateb.csv")
    result = Imports::Creator.new(@shop, uploaded_file: file).call
    @import = result.import
    mapping = @shop.supplier_mappings.create!(
      name: "GateB",
      fingerprint: @import.mapping_fingerprint,
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true
    )
    @import.update!(
      state: "mapped",
      supplier_mapping: mapping,
      supplier_name: "GateB",
      sku_column: "SKU",
      quantity_column: "Quantity"
    )
  end

  test "builds preview with matched unmatched and persisted compare quantity" do
    result = Imports::PreviewBuilder.new(
      @import,
      index_client: IndexClient.new,
      eligibility_client: EligibilityClient.new
    ).call

    assert result.success?, result.error
    @import.reload
    assert_equal "preview_ready", @import.state
    assert_equal 1, @import.matched_count
    assert_equal 1, @import.unmatched_count
    assert_equal 1, @import.eligible_count

    matched = @import.import_rows.find_by(original_sku: "SKU1")
    assert_equal "matched", matched.status
    assert_equal 7, matched.preview_available_quantity
    assert_equal 5, matched.proposed_quantity
  end

  test "fails closed without location" do
    @shop.shop_setting.update!(location_gid: nil, location_verified_at: nil)
    result = Imports::PreviewBuilder.new(
      @import,
      index_client: IndexClient.new,
      eligibility_client: EligibilityClient.new
    ).call
    assert_not result.success?
    assert_match(/location/i, result.error)
    assert_equal "matching_failed", @import.reload.state
  end
end
