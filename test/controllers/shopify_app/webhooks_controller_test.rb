# frozen_string_literal: true

require "test_helper"

class ShopifyApp::WebhooksControllerTest < ActionDispatch::IntegrationTest
  setup do
    @shop = shops(:one)
    @body = { "shop_id" => 1, "shop_domain" => @shop.shopify_domain }.to_json
    @secret = ShopifyApp.configuration.secret
  end

  test "rejects invalid hmac with 401 and does not enqueue" do
    assert_no_enqueued_jobs only: AppUninstalledJob do
      post "/webhooks/app_uninstalled",
        params: @body,
        headers: webhook_headers(topic: "app/uninstalled", hmac: "invalid")
    end

    assert_response :unauthorized
  end

  test "valid app/uninstalled enqueues job once and returns 200" do
    assert_enqueued_with(job: AppUninstalledJob) do
      post_webhook(topic: "app/uninstalled", path: "/webhooks/app_uninstalled", webhook_id: "wh-uninstall-1")
    end
    assert_response :ok
  end

  test "duplicate X-Shopify-Webhook-Id does not enqueue twice" do
    headers = webhook_headers(topic: "shop/redact", webhook_id: "wh-redact-dup")

    assert_enqueued_jobs 1, only: ShopRedactJob do
      post "/webhooks/shop_redact", params: @body, headers: headers
      assert_response :ok

      post "/webhooks/shop_redact", params: @body, headers: headers
      assert_response :ok
    end
  end

  test "customers/data_request enqueues no-op job" do
    assert_enqueued_with(job: CustomersDataRequestJob) do
      post_webhook(topic: "customers/data_request", path: "/webhooks/customers_data_request", webhook_id: "wh-cdr-1")
    end
    assert_response :ok
  end

  test "customers/redact enqueues no-op job" do
    assert_enqueued_with(job: CustomersRedactJob) do
      post_webhook(topic: "customers/redact", path: "/webhooks/customers_redact", webhook_id: "wh-cr-1")
    end
    assert_response :ok
  end

  test "customer compliance jobs do not raise when shop is missing" do
    assert_nothing_raised do
      CustomersDataRequestJob.perform_now(
        topic: "customers/data_request",
        shop_domain: "missing.myshopify.com",
        webhook: {}
      )
      CustomersRedactJob.perform_now(
        topic: "customers/redact",
        shop_domain: "missing.myshopify.com",
        webhook: {}
      )
    end
  end

  private

  def post_webhook(topic:, path:, webhook_id:)
    post path,
      params: @body,
      headers: webhook_headers(topic: topic, webhook_id: webhook_id)
  end

  def webhook_headers(topic:, webhook_id: "wh-1", hmac: nil)
    digest = OpenSSL::HMAC.digest("sha256", @secret, @body)
    {
      "CONTENT_TYPE" => "application/json",
      "HTTP_X_SHOPIFY_TOPIC" => topic,
      "HTTP_X_SHOPIFY_SHOP_DOMAIN" => @shop.shopify_domain,
      "HTTP_X_SHOPIFY_HMAC_SHA256" => hmac || Base64.strict_encode64(digest),
      "HTTP_X_SHOPIFY_WEBHOOK_ID" => webhook_id,
      "HTTP_X_SHOPIFY_API_VERSION" => "2026-10"
    }
  end
end
