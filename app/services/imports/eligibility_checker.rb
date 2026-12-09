# frozen_string_literal: true

module Imports
  class EligibilityChecker
    class Error < StandardError; end
    class Throttled < StandardError; end
    class TransientError < Error; end

    MAX_THROTTLE_RETRIES = 6

    QUERY = <<~GRAPHQL
      query InventoryEligibility($id: ID!, $locationId: ID!) {
        inventoryItem(id: $id) {
          id
          tracked
          inventoryLevel(locationId: $locationId) {
            id
            quantities(names: ["available"]) {
              name
              quantity
            }
          }
        }
      }
    GRAPHQL

    def initialize(import, location_gid:, client: nil)
      @import = import
      @location_gid = location_gid
      @client = client
    end

    def call
      @import.import_rows.where(status: "matched").find_each do |row|
        result = evaluate(row.inventory_item_gid)
        if result[:ok]
          row.update!(
            status: "matched",
            reason: nil,
            preview_available_quantity: result[:available]
          )
        else
          row.update!(
            status: "invalid",
            reason: result[:reason],
            preview_available_quantity: nil
          )
        end
      end
      @import.import_rows.reload
    end

    # Apply-time eligibility-only re-check. Never replaces preview_available_quantity.
    def recheck_row!(row)
      result = evaluate(row.inventory_item_gid)
      return true if result[:ok]
      raise TransientError, result[:reason] if result[:retryable]

      row.update!(apply_outcome: "skipped", apply_reason: result[:reason])
      false
    end

    # Read-only available quantity for reconciliation. Does not mutate import rows.
    def read_available(inventory_item_gid)
      evaluate(inventory_item_gid)
    end

    private

    def evaluate(inventory_item_gid)
      body = graphql_query_with_throttle(inventory_item_gid)
      if body["errors"].present?
        return { ok: false, retryable: true, reason: "Inventory eligibility query failed." }
      end

      item = body.dig("data", "inventoryItem")
      return { ok: false, reason: "Inventory item was not found." } if item.blank?
      return { ok: false, reason: "Inventory tracking is disabled for this variant." } unless item["tracked"]

      level = item["inventoryLevel"]
      return { ok: false, reason: "No active inventory level at the selected location." } if level.blank?

      available = Array(level["quantities"]).find { |q| q["name"] == "available" }&.fetch("quantity", nil)
      return { ok: false, reason: "Available quantity could not be read at the selected location." } if available.nil?

      { ok: true, available: Integer(available) }
    rescue Throttled
      { ok: false, retryable: true, reason: "Shopify throttled eligibility checks. Retry apply shortly." }
    end

    def graphql_query_with_throttle(inventory_item_gid)
      attempts = 0
      loop do
        body = graphql_query(inventory_item_gid)
        errors = Array(body["errors"])
        return body if errors.empty?

        if throttled?(errors)
          attempts += 1
          raise Throttled, "Throttled" if attempts > MAX_THROTTLE_RETRIES

          sleep_throttle(attempts)
          next
        end

        return body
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

    def graphql_query(inventory_item_gid)
      variables = { id: inventory_item_gid, locationId: @location_gid }
      raw = if @client
        @client.query(query: QUERY, variables: variables)
      else
        @import.shop.with_shopify_session do |session|
          client = ShopifyAPI::Clients::Graphql::Admin.new(session: session)
          client.query(query: QUERY, variables: variables).body
        end
      end
      raw.is_a?(Hash) ? raw : raw.body
    end
  end
end
