# frozen_string_literal: true

require "test_helper"

class ApplicationHelperTest < ActionView::TestCase
  test "abbreviated_gid returns trailing numeric id" do
    assert_equal "12345", abbreviated_gid("gid://shopify/ProductVariant/12345")
    assert_nil abbreviated_gid(nil)
    assert_nil abbreviated_gid("")
  end
end
