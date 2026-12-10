# frozen_string_literal: true

class ProcessedWebhook < ApplicationRecord
  validates :webhook_id, :topic, :shop_domain, presence: true
  validates :webhook_id, uniqueness: true

  # Returns true when this delivery is new and claimed for processing.
  def self.claim!(webhook_id:, topic:, shop_domain:)
    return true if webhook_id.blank?

    create!(webhook_id: webhook_id, topic: topic, shop_domain: shop_domain)
    true
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    false
  end
end
