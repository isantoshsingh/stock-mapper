# frozen_string_literal: true

module Inventory
  class OutcomeClassifier
    Result = Struct.new(:classification, :message, keyword_init: true)

    def self.call(response)
      new(response).call
    end

    def initialize(response)
      @response = response
    end

    def call
      return Result.new(classification: :unknown, message: @response.network_error) if @response.network_error.present?

      if @response.http_error.present?
        return classify_http_status(@response.http_error)
      end

      return Result.new(classification: :unknown, message: "Empty response body") if @response.body.blank?

      body = @response.body
      top_errors = Array(body["errors"])
      if top_errors.any?
        codes = top_errors.flat_map { |e| Array(e.dig("extensions", "code") || e["code"]) }.compact.map(&:to_s)
        messages = top_errors.map { |e| e["message"] }.join("; ")

        return Result.new(classification: :unknown, message: messages) if codes.include?("INTERNAL_SERVER_ERROR")
        return Result.new(classification: :transient, message: messages) if codes.include?("THROTTLED")
        # Shopify: expired/invalid credentials → HTTP 401.
        # Top-level ACCESS_DENIED on HTTP 200 means the token is valid but lacks scope
        # or the staff user lacks permission — refresh cannot fix that.
        # https://shopify.dev/docs/api/usage/response-codes
        # https://shopify.dev/docs/apps/build/authentication-authorization/manage-access-scopes
        if access_denied_signal?(codes, messages)
          return Result.new(classification: :failed, message: messages)
        end

        return Result.new(classification: :unknown, message: messages)
      end

      payload = body.dig("data", "inventorySetQuantities") || {}
      user_errors = Array(payload["userErrors"])
      if user_errors.empty?
        return Result.new(classification: :succeeded, message: nil)
      end

      codes = user_errors.map { |e| e["code"].to_s }
      messages = user_errors.map { |e| e["message"] }.join("; ")

      return Result.new(classification: :conflict, message: messages) if codes.include?("CHANGE_FROM_QUANTITY_STALE")
      return Result.new(classification: :transient, message: messages) if codes.include?("IDEMPOTENCY_CONCURRENT_REQUEST")
      return Result.new(classification: :needs_reconciliation, message: messages) if codes.include?("IDEMPOTENCY_KEY_PARAMETER_MISMATCH")
      return Result.new(classification: :needs_reconciliation, message: messages) if codes.include?("IDEMPOTENCY_PREVIOUS_ATTEMPT_FAILED")
      return Result.new(classification: :failed, message: messages) if codes.include?("ACCESS_DENIED")

      Result.new(classification: :failed, message: messages)
    end

    private

    def access_denied_signal?(codes, messages)
      codes.include?("ACCESS_DENIED") || messages.match?(/ACCESS_DENIED|Access denied|Unauthorized/i)
    end

    def classify_http_status(code)
      status = Integer(code)
      case status
      when 401
        # PRODUCT_SPEC §4.4.4: expired offline token → serialize refresh, same-key retry.
        Result.new(classification: :auth_refresh, message: "HTTP 401 Unauthorized")
      when 429
        Result.new(classification: :transient, message: "HTTP 429 Too Many Requests")
      when 500..599
        Result.new(classification: :unknown, message: "HTTP #{status}")
      else
        Result.new(classification: :unknown, message: "HTTP #{status}")
      end
    end
  end
end
