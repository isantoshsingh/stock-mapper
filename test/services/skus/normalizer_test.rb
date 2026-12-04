# frozen_string_literal: true

require "test_helper"

class Skus::NormalizerTest < ActiveSupport::TestCase
  test "default normalization trims collapses whitespace and casefolds" do
    normalizer = Skus::Normalizer.new
    assert_equal "abc 123", normalizer.call("  AbC   123  ")
  end

  test "optional strip leading zeros and dashes" do
    normalizer = Skus::Normalizer.new(strip_leading_zeros: true, strip_dashes: true)
    assert_equal "1234", normalizer.call("0012-34")
  end

  test "fingerprint changes when optional rules change" do
    a = Skus::Normalizer.new(strip_leading_zeros: false, strip_dashes: false).fingerprint
    b = Skus::Normalizer.new(strip_leading_zeros: true, strip_dashes: false).fingerprint
    assert_not_equal a, b
  end
end
