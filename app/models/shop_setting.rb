# frozen_string_literal: true

class ShopSetting < ApplicationRecord
  belongs_to :shop

  validates :location_gid, format: { with: /\Agid:\/\/shopify\/Location\/\d+\z/, allow_blank: true }

  def clear_location!
    update!(location_gid: nil, location_name: nil, location_verified_at: nil)
  end
end
