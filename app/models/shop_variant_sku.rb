# frozen_string_literal: true

class ShopVariantSku < ApplicationRecord
  belongs_to :shop
  belongs_to :sku_index_refresh

  validates :variant_gid, :inventory_item_gid, :normalization_fingerprint, presence: true
  validates :variant_gid, uniqueness: { scope: :shop_id }
end
