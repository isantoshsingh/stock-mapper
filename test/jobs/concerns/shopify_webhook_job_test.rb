# frozen_string_literal: true

require "test_helper"

class ShopifyWebhookJobTest < ActiveSupport::TestCase
  Metadata = ShopifyAPI::Webhooks::WebhookMetadata

  test "releases claim when enqueue fails so retries can proceed" do
    data = Metadata.new(
      topic: "shop/redact",
      shop: "retry.myshopify.com",
      body: {},
      api_version: "2026-10",
      webhook_id: "wh-enqueue-fail"
    )

    ShopRedactJob.stubs(:perform_later).raises(StandardError, "queue down")

    assert_raises(StandardError) { ShopRedactJob.handle(data: data) }
    assert_nil ProcessedWebhook.find_by(webhook_id: "wh-enqueue-fail")

    ShopRedactJob.unstub(:perform_later)
    ShopRedactJob.expects(:perform_later).once

    ShopRedactJob.handle(data: data)
    assert ProcessedWebhook.exists?(webhook_id: "wh-enqueue-fail")
  end
end
