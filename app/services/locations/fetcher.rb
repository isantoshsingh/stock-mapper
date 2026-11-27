# frozen_string_literal: true

module Locations
  class Fetcher
    QUERY = <<~GRAPHQL
      query ActiveLocations($cursor: String) {
        locations(first: 50, after: $cursor, includeInactive: false, includeLegacy: false) {
          pageInfo { hasNextPage endCursor }
          nodes {
            id
            name
            isActive
          }
        }
      }
    GRAPHQL

    def initialize(shop)
      @shop = shop
    end

    def call
      @shop.with_shopify_session do |session|
        client = ShopifyAPI::Clients::Graphql::Admin.new(session: session)
        locations = []
        cursor = nil

        loop do
          response = client.query(query: QUERY, variables: { cursor: cursor })
          body = response.body
          raise ShopifyQueryError, Array(body["errors"]).map { |e| e["message"] }.join(", ") if body["errors"].present?

          connection = body.dig("data", "locations") || {}
          nodes = connection.fetch("nodes", [])
          locations.concat(nodes.select { |node| node["isActive"] != false })

          page = connection.fetch("pageInfo", {})
          break unless page["hasNextPage"]

          cursor = page["endCursor"]
        end

        locations
      end
    end

    class ShopifyQueryError < StandardError; end
  end
end
