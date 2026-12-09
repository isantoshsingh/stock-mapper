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
        codes = top_errors.flat_map { |e| Array(e.dig("extensions", "code") || e["code"]) }.compact
        messages = top_errors.map { |e| e["message"] }.join("; ")

        return Result.new(classification: :unknown, message: messages) if codes.include?("INTERNAL_SERVER_ERROR")
        return Result.new(classification: :transient, message: messages) if codes.include?("THROTTLED")
        # Expired offline token often arrives as HTTP 200 + top-level ACCESS_DENIED.
        # Same path as HTTP 401: refresh once, then same-key retry (PRODUCT_SPEC §4.4.4).
        if codes.include?("ACCESS_DENIED") || messages.match?(/ACCESS_DENIED|Access denied|Unauthorized/i)
          return Result.new(classification: :auth_refresh, message: messages)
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
      # Mutation userErrors ACCESS_DENIED is treated as permanent permission failure
      # (e.g. missing scope), not token expiry.
      return Result.new(classification: :failed, message: messages) if codes.include?("ACCESS_DENIED")

      Result.new(classification: :failed, message: messages)
    end

    private

    def classify_http_status(code)
      status = Integer(code)
      case status
      when 401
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
