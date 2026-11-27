# frozen_string_literal: true

module ShopScoped
  extend ActiveSupport::Concern

  included do
    before_action :set_shop
  end

  private

  def set_shop
    domain = current_shopify_domain
    @shop = Shop.find_by!(shopify_domain: domain)
  end

  def current_shop
    @shop
  end
end
