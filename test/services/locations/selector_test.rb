# frozen_string_literal: true

require "test_helper"

class Locations::SelectorTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
  end

  test "persists verified active location" do
    Locations::Fetcher.any_instance.stubs(:call).returns([
      { "id" => "gid://shopify/Location/99", "name" => "Main", "isActive" => true }
    ])

    setting = Locations::Selector.new(@shop, location_gid: "gid://shopify/Location/99").call
    assert_equal "gid://shopify/Location/99", setting.location_gid
    assert_equal "Main", setting.location_name
    assert setting.location_verified_at.present?
    assert @shop.location_configured?
  end

  test "rejects unknown location gid" do
    Locations::Fetcher.any_instance.stubs(:call).returns([])
    assert_raises(ArgumentError) do
      Locations::Selector.new(@shop, location_gid: "gid://shopify/Location/1").call
    end
  end
end
