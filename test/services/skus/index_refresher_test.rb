# frozen_string_literal: true

require "test_helper"

class Skus::IndexRefresherTest < ActiveSupport::TestCase
  class FakeClient
    def initialize(pages)
      @pages = pages
      @calls = 0
    end

    def query(query:, variables:)
      page = @pages[@calls] || { "data" => { "productVariants" => { "nodes" => [], "pageInfo" => { "hasNextPage" => false } } } }
      @calls += 1
      page
    end
  end

  setup do
    @shop = shops(:one)
    @normalizer = Skus::Normalizer.new
  end

  test "persists complete index and fails closed on graphql errors" do
    client = FakeClient.new([
      {
        "data" => {
          "productVariants" => {
            "nodes" => [
              {
                "id" => "gid://shopify/ProductVariant/1",
                "sku" => "ABC",
                "title" => "Default",
                "displayName" => "Widget - Default",
                "product" => { "title" => "Widget" },
                "inventoryItem" => { "id" => "gid://shopify/InventoryItem/1" }
              }
            ],
            "pageInfo" => { "hasNextPage" => false }
          }
        }
      }
    ])

    refresh = Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: client).call
    assert refresh.complete?
    assert_equal 1, refresh.variant_count
    assert_equal 1, @shop.shop_variant_skus.reload.count
    assert_equal "abc", @shop.shop_variant_skus.reload.first.normalized_key
  end

  test "marks refresh failed when shopify returns errors" do
    client = FakeClient.new([ { "errors" => [ { "message" => "boom" } ] } ])

    assert_raises(Skus::IndexRefresher::Error) do
      Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: client).call
    end
    assert_equal "failed", @shop.sku_index_refreshes.order(:id).last.status
  end

  test "retries throttled pages then completes" do
    ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] = "1"
    client = FakeClient.new([
      { "errors" => [ { "message" => "Throttled", "extensions" => { "code" => "THROTTLED" } } ] },
      {
        "data" => {
          "productVariants" => {
            "nodes" => [
              {
                "id" => "gid://shopify/ProductVariant/9",
                "sku" => "T1",
                "title" => "Default",
                "displayName" => "T - Default",
                "product" => { "title" => "T" },
                "inventoryItem" => { "id" => "gid://shopify/InventoryItem/9" }
              }
            ],
            "pageInfo" => { "hasNextPage" => false }
          }
        }
      }
    ])

    refresh = Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: client).call
    ENV.delete("STOCK_MAPPER_APPLY_NO_SLEEP")
    assert refresh.complete?
    assert_equal 1, refresh.variant_count
  end

  test "rebuilds a fresh snapshot even when a complete refresh already exists" do
    first_client = FakeClient.new([
      {
        "data" => {
          "productVariants" => {
            "nodes" => [
              {
                "id" => "gid://shopify/ProductVariant/1",
                "sku" => "OLD",
                "title" => "Default",
                "displayName" => "Widget - Default",
                "product" => { "title" => "Widget" },
                "inventoryItem" => { "id" => "gid://shopify/InventoryItem/1" }
              }
            ],
            "pageInfo" => { "hasNextPage" => false }
          }
        }
      }
    ])
    first = Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: first_client).call
    assert first.complete?

    second_client = FakeClient.new([
      {
        "data" => {
          "productVariants" => {
            "nodes" => [
              {
                "id" => "gid://shopify/ProductVariant/2",
                "sku" => "NEW",
                "title" => "Default",
                "displayName" => "Widget - Default",
                "product" => { "title" => "Widget" },
                "inventoryItem" => { "id" => "gid://shopify/InventoryItem/2" }
              }
            ],
            "pageInfo" => { "hasNextPage" => false }
          }
        }
      }
    ])
    second = Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: second_client).call
    assert second.complete?
    assert_not_equal first.id, second.id
    assert_equal [ "new" ], @shop.shop_variant_skus.reload.map(&:normalized_key)
  end
end
