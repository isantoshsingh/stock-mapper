# frozen_string_literal: true

module Locations
  class Selector
    def initialize(shop, location_gid:)
      @shop = shop
      @location_gid = location_gid
    end

    def call
      locations = Fetcher.new(@shop).call
      match = locations.find { |location| location["id"] == @location_gid }
      raise ArgumentError, "Location is not an active location for this shop" unless match

      setting = @shop.setting
      setting.update!(
        location_gid: match["id"],
        location_name: match["name"],
        location_verified_at: Time.current
      )
      setting
    end
  end
end
