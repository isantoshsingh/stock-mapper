# frozen_string_literal: true

module ShopifyWebhookJob
  extend ActiveSupport::Concern

  class_methods do
    # shopify_api 16+ passes WebhookMetadata via handle(data:).
    def handle(data:)
      claimed = ProcessedWebhook.claim!(
        webhook_id: data.webhook_id,
        topic: data.topic,
        shop_domain: data.shop
      )
      return unless claimed

      begin
        perform_later(
          topic: data.topic,
          shop_domain: data.shop,
          webhook: data.body,
          webhook_id: data.webhook_id
        )
      rescue StandardError
        # Release the claim so Shopify can retry this webhook_id successfully.
        ProcessedWebhook.release!(data.webhook_id)
        raise
      end
    end
  end
end
