# frozen_string_literal: true

class AppUninstalledJob < ApplicationJob
  extend ShopifyAPI::Webhooks::WebhookHandler
  include ShopifyWebhookJob

  def perform(topic:, shop_domain:, webhook:, webhook_id: nil)
    shop = Shop.find_by(shopify_domain: shop_domain)

    if shop.nil?
      logger.info("#{self.class} no-op: shop '#{shop_domain}' not found")
      return
    end

    logger.info("#{self.class} started for shop '#{shop_domain}' webhook_id=#{webhook_id}")
    shop.mark_uninstalled!
  end
end
