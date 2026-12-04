# frozen_string_literal: true

module Inventory
  class MutationClient
    # Docs: https://shopify.dev/docs/api/admin-graphql/2026-10/mutations/inventorySetQuantities
    MUTATION = <<~GRAPHQL
      mutation inventorySetQuantities($input: InventorySetQuantitiesInput!, $idempotencyKey: String!) {
        inventorySetQuantities(input: $input) @idempotent(key: $idempotencyKey) {
          inventoryAdjustmentGroup {
            reason
            referenceDocumentUri
            changes {
              name
              delta
              quantityAfterChange
            }
          }
          userErrors {
            code
            field
            message
          }
        }
      }
    GRAPHQL

    Response = Struct.new(:body, :http_error, :network_error, keyword_init: true)

    def initialize(shop, client: nil)
      @shop = shop
      @client = client
    end

    def call(input:, idempotency_key:)
      variables = { input: input, idempotencyKey: idempotency_key }
      raw = if @client
        @client.query(query: MUTATION, variables: variables)
      else
        @shop.with_shopify_session do |session|
          client = ShopifyAPI::Clients::Graphql::Admin.new(session: session)
          client.query(query: MUTATION, variables: variables)
        end
      end

      body = raw.is_a?(Hash) ? raw : (raw.respond_to?(:body) ? raw.body : raw)
      Response.new(body: body, http_error: nil, network_error: nil)
    rescue ShopifyAPI::Errors::HttpResponseError => e
      Response.new(body: safe_http_body(e), http_error: e.code, network_error: nil)
    rescue Errno::ECONNRESET, Errno::ETIMEDOUT, Net::OpenTimeout, Net::ReadTimeout, Timeout::Error => e
      Response.new(body: nil, http_error: nil, network_error: e.message)
    end

    private

    def safe_http_body(error)
      response = error.response
      return nil unless response.respond_to?(:body)

      body = response.body
      body.is_a?(Hash) ? body : nil
    rescue StandardError
      nil
    end
  end
end
