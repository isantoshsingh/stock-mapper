# frozen_string_literal: true

class ShopRedactJob < ApplicationJob
  extend ShopifyAPI::Webhooks::WebhookHandler
  include ShopifyWebhookJob

  def perform(topic:, shop_domain:, webhook:, webhook_id: nil)
    shop = Shop.find_by(shopify_domain: shop_domain)

    # Idempotent: duplicate redact after deletion is a no-op success.
    if shop.nil?
      logger.info("#{self.class} no-op: shop '#{shop_domain}' already absent")
      return
    end

    logger.info("#{self.class} redacting shop '#{shop_domain}' webhook_id=#{webhook_id}")
    Shops::Redactor.new(shop).call
  end
end
