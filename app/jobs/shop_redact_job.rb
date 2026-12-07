# frozen_string_literal: true

class ShopRedactJob < ActiveJob::Base
  extend ShopifyAPI::Webhooks::WebhookHandler

  def self.handle(topic:, shop:, body:, webhook_id:, api_version:)
    perform_later(topic: topic, shop_domain: shop, webhook: body)
  end

  def perform(topic:, shop_domain:, webhook:)
    shop = Shop.find_by(shopify_domain: shop_domain)

    # Idempotent: duplicate redact after deletion is a no-op success.
    if shop.nil?
      logger.info("#{self.class} no-op: shop '#{shop_domain}' already absent")
      return
    end

    logger.info("#{self.class} redacting shop '#{shop_domain}'")
    Shops::Redactor.new(shop).call
  end
end
