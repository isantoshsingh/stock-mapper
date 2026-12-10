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

  def stub_max_pages(value)
    previous = Skus::IndexRefresher::MAX_PAGINATED_PAGES
    Skus::IndexRefresher.send(:remove_const, :MAX_PAGINATED_PAGES)
    Skus::IndexRefresher.const_set(:MAX_PAGINATED_PAGES, value)
    yield
  ensure
    Skus::IndexRefresher.send(:remove_const, :MAX_PAGINATED_PAGES)
    Skus::IndexRefresher.const_set(:MAX_PAGINATED_PAGES, previous)
  end

  def stub_bulk_timeout(value)
    previous = Skus::IndexRefresher::BULK_POLL_TIMEOUT_SECONDS
    Skus::IndexRefresher.send(:remove_const, :BULK_POLL_TIMEOUT_SECONDS)
    Skus::IndexRefresher.const_set(:BULK_POLL_TIMEOUT_SECONDS, value)
    yield
  ensure
    Skus::IndexRefresher.send(:remove_const, :BULK_POLL_TIMEOUT_SECONDS)
    Skus::IndexRefresher.const_set(:BULK_POLL_TIMEOUT_SECONDS, previous)
  end

  def bulk_run_response(id: "gid://shopify/BulkOperation/99")
    {
      "data" => {
        "bulkOperationRunQuery" => {
          "bulkOperation" => { "id" => id, "status" => "CREATED" },
          "userErrors" => []
        }
      }
    }
  end

  def bulk_status_response(id:, status:, url: "https://example.test/bulk.jsonl", object_count: "2", error_code: nil)
    {
      "data" => {
        "bulkOperation" => {
          "id" => id,
          "status" => status,
          "errorCode" => error_code,
          "url" => url,
          "objectCount" => object_count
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

  test "switches to bulk when pagination budget is hit even if hasNextPage is false" do
    stub_max_pages(2) do
      client = FakeClient.new([
        paginated_page(nodes: [ variant_node(id: 1, sku: "A") ], has_next: true),
        paginated_page(nodes: [ variant_node(id: 2, sku: "B") ], has_next: false),
        bulk_run_response,
        bulk_status_response(id: "gid://shopify/BulkOperation/99", status: "COMPLETED", object_count: "2")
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
    end
  end

  test "fails closed when bulk operation fails" do
    stub_max_pages(1) do
      client = FakeClient.new([
        paginated_page(nodes: [ variant_node(id: 1, sku: "A") ], has_next: true),
        bulk_run_response(id: "gid://shopify/BulkOperation/7"),
        bulk_status_response(
          id: "gid://shopify/BulkOperation/7",
          status: "FAILED",
          url: nil,
          object_count: "0",
          error_code: "INTERNAL_SERVER_ERROR"
        )
      ])

      assert_raises(Skus::IndexRefresher::Error) do
        Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: client).call
      end
      refresh = @shop.sku_index_refreshes.order(:id).last
      assert_equal "failed", refresh.status
      assert_equal "gid://shopify/BulkOperation/7", refresh.bulk_operation_id
      assert_match(/failed/i, refresh.error_message)
    end
  end

  test "fails closed when bulk completes without a result URL" do
    stub_max_pages(1) do
      client = FakeClient.new([
        paginated_page(nodes: [ variant_node(id: 1, sku: "A") ], has_next: true),
        bulk_run_response(id: "gid://shopify/BulkOperation/8"),
        bulk_status_response(id: "gid://shopify/BulkOperation/8", status: "COMPLETED", url: nil, object_count: "5")
      ])

      error = assert_raises(Skus::IndexRefresher::Error) do
        Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: client).call
      end
      assert_match(/without a result URL/i, error.message)
      assert_equal "failed", @shop.sku_index_refreshes.order(:id).last.status
    end
  end

  test "fails closed when ingested rows do not match objectCount" do
    stub_max_pages(1) do
      client = FakeClient.new([
        paginated_page(nodes: [ variant_node(id: 1, sku: "A") ], has_next: true),
        bulk_run_response(id: "gid://shopify/BulkOperation/9"),
        bulk_status_response(id: "gid://shopify/BulkOperation/9", status: "COMPLETED", object_count: "3")
      ])
      jsonl = [
        variant_node(id: 10, sku: "BULK1").to_json,
        variant_node(id: 11, sku: "BULK2").to_json
      ].join("\n")

      error = assert_raises(Skus::IndexRefresher::Error) do
        Skus::IndexRefresher.new(
          @shop,
          normalizer: @normalizer,
          client: client,
          jsonl_fetcher: ->(_url) { jsonl }
        ).call
      end
      assert_match(/objectCount=3/i, error.message)
      assert_equal "failed", @shop.sku_index_refreshes.order(:id).last.status
    end
  end

  test "fails closed when bulk poll exceeds timeout while still running" do
    stub_max_pages(1) do
      stub_bulk_timeout(0) do
        client = FakeClient.new([
          paginated_page(nodes: [ variant_node(id: 1, sku: "A") ], has_next: true),
          bulk_run_response(id: "gid://shopify/BulkOperation/10"),
          bulk_status_response(id: "gid://shopify/BulkOperation/10", status: "RUNNING", url: nil, object_count: "0")
        ])

        error = assert_raises(Skus::IndexRefresher::Error) do
          Skus::IndexRefresher.new(@shop, normalizer: @normalizer, client: client).call
        end
        assert_match(/timed out/i, error.message)
        assert_equal "failed", @shop.sku_index_refreshes.order(:id).last.status
      end
    end
  end
end
