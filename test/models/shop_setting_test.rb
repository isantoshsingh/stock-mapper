# frozen_string_literal: true

require "test_helper"

class ShopSettingTest < ActiveSupport::TestCase
  test "location_configured requires gid and verified_at" do
    shop = shops(:one)
    setting = shop.setting
    setting.update!(location_gid: nil, location_name: nil, location_verified_at: nil)
    assert_not shop.location_configured?

    setting.update!(
      location_gid: "gid://shopify/Location/1",
      location_name: "Warehouse",
      location_verified_at: Time.current
    )
    assert shop.location_configured?
  end
end
