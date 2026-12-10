# frozen_string_literal: true

require "test_helper"

class Skus::IndexRefresherTest < ActiveSupport::TestCase
  class FakeClient
    def initialize(responses)
      @responses = responses
      @calls = []
    end

    attr_reader :calls

    def query(query:, variables:)
      @calls << { query: query, variables: variables }
      response = @responses.shift
      raise "FakeClient exhausted for query=#{query.lines.first.to_s.strip}" if response.nil?

      response.respond_to?(:call) ? response.call(query: query, variables: variables) : response
    end
  end

  setup do
    @shop = shops(:one)
    @normalizer = Skus::Normalizer.new
    ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] = "1"
  end

  teardown do
    ENV.delete("STOCK_MAPPER_APPLY_NO_SLEEP")
  end

  def variant_node(id:, sku:)
    {
      "id" => "gid://shopify/ProductVariant/#{id}",
      "sku" => sku,
      "title" => "Default",
      "displayName" => "Widget - Default",
      "product" => { "title" => "Widget" },
      "inventoryItem" => { "id" => "gid://shopify/InventoryItem/#{id}" }
    }
  end

  def paginated_page(nodes:, has_next:)
    {
      "data" => {
        "productVariants" => {
          "nodes" => nodes,
          "pageInfo" => { "hasNextPage" => has_next, "endCursor" => "cursor-#{nodes.first&.dig("id")}" }
        }
      }
    }
  end

  test "persists complete index and fails closed on graphql errors" do
    client = FakeClient.new([
      paginated_page(nodes: [ variant_node(id: 1, sku: "ABC") ], has_next: false)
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
    client = FakeClient.new([
      { "errors" => [ { "message" => "Throttled", "extensions" => { "code" => "THROTTLED" } } ] },
      paginated_page(nodes: [ variant_node(id: 9, sku: "T1") ], has_next: false)
    ])

    refresh = Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: client).call
    assert refresh.complete?
    assert_equal 1, refresh.variant_count
  end

  test "rebuilds a fresh snapshot even when a complete refresh already exists" do
    first_client = FakeClient.new([
      paginated_page(nodes: [ variant_node(id: 1, sku: "OLD") ], has_next: false)
    ])
    first = Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: first_client).call
    assert first.complete?

    second_client = FakeClient.new([
      paginated_page(nodes: [ variant_node(id: 2, sku: "NEW") ], has_next: false)
    ])
    second = Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: second_client).call
    assert second.complete?
    assert_not_equal first.id, second.id
    assert_equal [ "new" ], @shop.shop_variant_skus.reload.map(&:normalized_key)
  end

  test "switches to bulk operation when pagination budget is exhausted" do
    previous = Skus::IndexRefresher::MAX_PAGINATED_PAGES
    Skus::IndexRefresher.send(:remove_const, :MAX_PAGINATED_PAGES)
    Skus::IndexRefresher.const_set(:MAX_PAGINATED_PAGES, 2)

    client = FakeClient.new([
      paginated_page(nodes: [ variant_node(id: 1, sku: "A") ], has_next: true),
      paginated_page(nodes: [ variant_node(id: 2, sku: "B") ], has_next: true),
      {
        "data" => {
          "bulkOperationRunQuery" => {
            "bulkOperation" => { "id" => "gid://shopify/BulkOperation/99", "status" => "CREATED" },
            "userErrors" => []
          }
        }
      },
      {
        "data" => {
          "bulkOperation" => {
            "id" => "gid://shopify/BulkOperation/99",
            "status" => "COMPLETED",
            "errorCode" => nil,
            "url" => "https://example.test/bulk.jsonl",
            "objectCount" => "2"
          }
        }
      }
    ])
    jsonl = [
      variant_node(id: 10, sku: "BULK1").to_json,
      variant_node(id: 11, sku: "BULK2").to_json
    ].join("\n")

    refresh = Skus::IndexRefresher.new(
      @shop,
      normalizer: @normalizer,
      client: client,
      jsonl_fetcher: ->(_url) { jsonl }
    ).call

    assert refresh.complete?
    assert_equal "gid://shopify/BulkOperation/99", refresh.bulk_operation_id
    assert_equal 2, refresh.variant_count
    assert_equal %w[bulk1 bulk2], @shop.shop_variant_skus.reload.map(&:normalized_key).sort
    assert client.calls.any? { |c| c[:query].include?("bulkOperationRunQuery") }
  ensure
    Skus::IndexRefresher.send(:remove_const, :MAX_PAGINATED_PAGES)
    Skus::IndexRefresher.const_set(:MAX_PAGINATED_PAGES, previous)
  end

  test "fails closed when bulk operation fails" do
    previous = Skus::IndexRefresher::MAX_PAGINATED_PAGES
    Skus::IndexRefresher.send(:remove_const, :MAX_PAGINATED_PAGES)
    Skus::IndexRefresher.const_set(:MAX_PAGINATED_PAGES, 1)

    client = FakeClient.new([
      paginated_page(nodes: [ variant_node(id: 1, sku: "A") ], has_next: true),
      {
        "data" => {
          "bulkOperationRunQuery" => {
            "bulkOperation" => { "id" => "gid://shopify/BulkOperation/7", "status" => "CREATED" },
            "userErrors" => []
          }
        }
      },
      {
        "data" => {
          "bulkOperation" => {
            "id" => "gid://shopify/BulkOperation/7",
            "status" => "FAILED",
            "errorCode" => "INTERNAL_SERVER_ERROR",
            "url" => nil,
            "objectCount" => "0"
          }
        }
      }
    ])

    assert_raises(Skus::IndexRefresher::Error) do
      Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: client).call
    end
    refresh = @shop.sku_index_refreshes.order(:id).last
    assert_equal "failed", refresh.status
    assert_equal "gid://shopify/BulkOperation/7", refresh.bulk_operation_id
    assert_match(/failed/i, refresh.error_message)
  ensure
    Skus::IndexRefresher.send(:remove_const, :MAX_PAGINATED_PAGES)
    Skus::IndexRefresher.const_set(:MAX_PAGINATED_PAGES, previous)
  end
end
