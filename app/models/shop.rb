# frozen_string_literal: true

class Shop < ApplicationRecord
  include ShopifyApp::ShopSessionStorage

  has_one :shop_setting, dependent: :destroy
  has_many :supplier_mappings, dependent: :destroy
  has_many :imports, dependent: :destroy

  def api_version
    ShopifyApp.configuration.api_version
  end

  def setting
    shop_setting || create_shop_setting!
  end

  def location_configured?
    setting.location_gid.present? && setting.location_verified_at.present?
  end
end
