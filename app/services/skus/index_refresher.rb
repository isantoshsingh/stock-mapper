# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module Skus
  class IndexRefresher
    class Error < StandardError; end
    class Throttled < StandardError; end

    MAX_THROTTLE_RETRIES = 6
    # GraphQL connection pagination stops around 25,000 objects (§5.4.1).
    PAGE_SIZE = 100
    MAX_PAGINATED_PAGES = 250
    MAX_BULK_POLL_ATTEMPTS = 120
    BULK_POLL_INTERVAL_SECONDS = 1.0

    # Paginated whole-shop variant index. Persists incrementally; matching must not
    # start unless status=complete for the required normalization fingerprint.
    QUERY = <<~GRAPHQL
      query ProductVariantsForSkuIndex($cursor: String) {
        productVariants(first: #{PAGE_SIZE}, after: $cursor) {
          pageInfo { hasNextPage endCursor }
          nodes {
            id
            sku
            title
            displayName
            product { title }
            inventoryItem { id }
          }
        }
      }
    GRAPHQL

    BULK_QUERY = <<~GRAPHQL.squish
      {
        productVariants {
          edges {
            node {
              id
              sku
              title
              displayName
              product { title }
              inventoryItem { id }
            }
          }
        }
      }
    GRAPHQL

    RUN_BULK = <<~GRAPHQL
      mutation BulkSkuIndex($query: String!) {
        bulkOperationRunQuery(query: $query) {
          bulkOperation { id status }
          userErrors { field message }
        }
      }
    GRAPHQL

    POLL_BULK = <<~GRAPHQL
      query BulkSkuIndexStatus($id: ID!) {
        bulkOperation(id: $id) {
          id
          status
          errorCode
          url
          objectCount
        }
      }
    GRAPHQL

    def initialize(shop, normalizer:, client: nil, jsonl_fetcher: nil)
      @shop = shop
      @normalizer = normalizer
      @client = client
      @jsonl_fetcher = jsonl_fetcher
      @fingerprint = normalizer.fingerprint
      @refresh = nil
      @pages = nil
    end

    # Spec §5.4.1: rebuild/refresh at the start of each import's Layer 3 matching.
    # Standalone path: fetch outside the lock, then swap under the shop lock.
    def call
      prepare!
      @shop.with_lock { commit! }
      @refresh
    rescue StandardError => e
      persist_failure!(e)
      raise Error, "SKU index refresh failed: #{e.message}"
    end

    # Network I/O only. Caller must hold the shop lock around commit! + matching.
    def prepare!
      @refresh = @shop.sku_index_refreshes.create!(
        normalization_fingerprint: @fingerprint,
        status: "pending",
        variant_count: 0
      )
      @pages = fetch_catalogue_pages
      self
    end

    # Swap snapshot under the caller's shop lock. No Shopify network calls.
    def commit!
      raise Error, "Index refresh was not prepared." if @refresh.blank? || @pages.nil?

      replace_index!(@refresh, @pages)
      @refresh.update!(
        status: "complete",
        refreshed_at: Time.current,
        error_message: nil
      )
      @refresh
    end

    def persist_failure!(error)
      return if @refresh.blank?

      @refresh.update!(status: "failed", error_message: error.message)
    end

    private

    def fetch_catalogue_pages
      pages = fetch_paginated_pages
      return pages if pages

      fetch_bulk_pages
    end

    # Returns page arrays when the catalogue fits under the pagination budget.
    # Returns nil when still truncated at the budget so the caller can use bulk ops.
    def fetch_paginated_pages
      pages = []
      cursor = nil
      page_count = 0

      loop do
        body = graphql_query_with_throttle(QUERY, { cursor: cursor })
        connection = body.dig("data", "productVariants") || {}
        pages << connection.fetch("nodes", [])
        page_count += 1
        page = connection.fetch("pageInfo", {})
        break unless page["hasNextPage"]

        if page_count >= MAX_PAGINATED_PAGES
          Rails.logger.info(
            "[IndexRefresher] shop=#{@shop.id} hit pagination budget (#{MAX_PAGINATED_PAGES} pages); switching to bulk operation"
          )
          return nil
        end

        cursor = page["endCursor"]
      end

      pages
    end

    def fetch_bulk_pages
      operation = start_bulk_operation!
      @refresh.update!(bulk_operation_id: operation["id"])
      completed = poll_bulk_operation!(operation["id"])
      download_bulk_jsonl_pages(completed["url"])
    end

    def start_bulk_operation!
      body = graphql_query_with_throttle(RUN_BULK, { query: BULK_QUERY })
      payload = body.dig("data", "bulkOperationRunQuery") || {}
      errors = Array(payload["userErrors"])
      raise Error, errors.map { |e| e["message"] }.join(", ") if errors.any?

      operation = payload["bulkOperation"]
      raise Error, "bulkOperationRunQuery returned no operation." if operation.blank?

      operation
    end

    def poll_bulk_operation!(operation_id)
      attempts = 0
      loop do
        body = graphql_query_with_throttle(POLL_BULK, { id: operation_id })
        operation = body.dig("data", "bulkOperation")
        raise Error, "Bulk operation #{operation_id} was not found." if operation.blank?

        status = operation["status"].to_s
        case status
        when "COMPLETED"
          return operation
        when "FAILED", "CANCELED", "CANCELING"
          code = operation["errorCode"].presence
          raise Error, "Bulk SKU index operation #{status.downcase}#{" (#{code})" if code}."
        when "CREATED", "RUNNING"
          attempts += 1
          raise Error, "Bulk SKU index operation timed out." if attempts > MAX_BULK_POLL_ATTEMPTS

          sleep_bulk_poll
        else
          raise Error, "Unexpected bulk operation status: #{status.presence || "blank"}."
        end
      end
    end

    def download_bulk_jsonl_pages(url)
      return [] if url.blank?

      jsonl = fetch_jsonl(url)
      pages = []
      batch = []

      jsonl.each_line do |line|
        line = line.strip
        next if line.empty?

        node = JSON.parse(line)
        # Root productVariants bulk query emits one ProductVariant object per line.
        next unless node.is_a?(Hash) && node["id"].to_s.include?("ProductVariant")

        batch << node
        if batch.size >= PAGE_SIZE
          pages << batch
          batch = []
        end
      end
      pages << batch if batch.any?
      pages
    rescue JSON::ParserError => e
      raise Error, "Bulk SKU index JSONL was invalid: #{e.message}"
    end

    def fetch_jsonl(url)
      return @jsonl_fetcher.call(url) if @jsonl_fetcher

      uri = URI.parse(url)
      response = Net::HTTP.get_response(uri)
      unless response.is_a?(Net::HTTPSuccess)
        raise Error, "Bulk SKU index download failed (HTTP #{response.code})."
      end

      response.body
    end

    def replace_index!(refresh, pages)
      @shop.shop_variant_skus.delete_all

      count = 0
      pages.each do |nodes|
        rows = nodes.map do |node|
          raw = node["sku"].to_s
          {
            shop_id: @shop.id,
            sku_index_refresh_id: refresh.id,
            variant_gid: node["id"],
            inventory_item_gid: node.dig("inventoryItem", "id"),
            raw_sku: raw,
            normalized_key: @normalizer.call(raw),
            normalization_fingerprint: @fingerprint,
            variant_title: node["title"].presence || node["displayName"],
            product_title: node.dig("product", "title"),
            created_at: Time.current,
            updated_at: Time.current
          }
        end

        rows.reject! { |row| row[:inventory_item_gid].blank? }
        ShopVariantSku.insert_all(rows) if rows.any?
        count += rows.size
        refresh.update_column(:variant_count, count)
      end

      refresh.update_column(:variant_count, count)
    end

    def graphql_query_with_throttle(query, variables)
      attempts = 0
      loop do
        body = graphql_query(query, variables)
        errors = Array(body["errors"])
        if errors.empty?
          return body
        end

        if throttled?(errors)
          attempts += 1
          raise Throttled, "Throttled" if attempts > MAX_THROTTLE_RETRIES

          sleep_throttle(attempts)
          next
        end

        raise Error, errors.map { |e| e["message"] }.join(", ")
      end
    end

    def throttled?(errors)
      errors.any? do |error|
        code = error.dig("extensions", "code") || error["code"]
        code.to_s == "THROTTLED" || error["message"].to_s.match?(/throttled/i)
      end
    end

    def sleep_throttle(attempts)
      return if ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] == "1"

      base = [ 0.5 * (2**(attempts - 1)), 8.0 ].min
      sleep(base + rand * 0.25)
    end

    def sleep_bulk_poll
      return if ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] == "1"

      sleep(BULK_POLL_INTERVAL_SECONDS)
    end

    def graphql_query(query, variables)
      raw = if @client
        @client.query(query: query, variables: variables)
      else
        @shop.with_shopify_session do |session|
          client = ShopifyAPI::Clients::Graphql::Admin.new(session: session)
          client.query(query: query, variables: variables)
        end
      end
      raw.is_a?(Hash) ? raw : raw.body
    end
  end
end
