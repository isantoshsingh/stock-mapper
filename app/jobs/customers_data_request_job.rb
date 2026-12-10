# frozen_string_literal: true

class CustomersDataRequestJob < ApplicationJob
  extend ShopifyAPI::Webhooks::WebhookHandler
  include ShopifyWebhookJob

  # App does not store customer/order PII — acknowledge with a no-op.
  def perform(topic:, shop_domain:, webhook:, webhook_id: nil)
    logger.info(
      "#{self.class} no-op for shop '#{shop_domain}' webhook_id=#{webhook_id} " \
      "(no customer data stored)"
    )
  end
end
