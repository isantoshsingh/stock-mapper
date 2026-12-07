# frozen_string_literal: true

module Skus
  class IndexRefresher
    class Error < StandardError; end
    class Throttled < StandardError; end

    MAX_THROTTLE_RETRIES = 6

    # Paginated whole-shop variant index. Persists incrementally; matching must not
    # start unless status=complete for the required normalization fingerprint.
    QUERY = <<~GRAPHQL
      query ProductVariantsForSkuIndex($cursor: String) {
        productVariants(first: 100, after: $cursor) {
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

    def initialize(shop, normalizer:, client: nil)
      @shop = shop
      @normalizer = normalizer
      @client = client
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
      @pages = fetch_all_pages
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

    def fetch_all_pages
      pages = []
      cursor = nil
      loop do
        body = graphql_query_with_throttle(cursor)
        connection = body.dig("data", "productVariants") || {}
        pages << connection.fetch("nodes", [])
        page = connection.fetch("pageInfo", {})
        break unless page["hasNextPage"]

        cursor = page["endCursor"]
      end
      pages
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

    def graphql_query_with_throttle(cursor)
      attempts = 0
      loop do
        body = graphql_query(cursor)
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

    def graphql_query(cursor)
      raw = if @client
        @client.query(query: QUERY, variables: { cursor: cursor })
      else
        @shop.with_shopify_session do |session|
          client = ShopifyAPI::Clients::Graphql::Admin.new(session: session)
          client.query(query: QUERY, variables: { cursor: cursor })
        end
      end
      raw.is_a?(Hash) ? raw : raw.body
    end
  end
end
