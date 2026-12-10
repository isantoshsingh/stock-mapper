# frozen_string_literal: true

require "test_helper"

class Mappings::FingerprintTest < ActiveSupport::TestCase
  test "same structure produces same fingerprint" do
    a = Mappings::Fingerprint.call(headers: [ "SKU", "Quantity" ], has_header: true)
    b = Mappings::Fingerprint.call(headers: [ "sku", "quantity" ], has_header: true)
    assert_equal a, b
  end

  test "header presence changes fingerprint" do
    a = Mappings::Fingerprint.call(headers: [ "SKU", "Quantity" ], has_header: true)
    b = Mappings::Fingerprint.call(headers: [ "SKU", "Quantity" ], has_header: false)
    assert_not_equal a, b
  end

  test "changed headers do not match" do
    a = Mappings::Fingerprint.call(headers: [ "SKU", "Quantity" ], has_header: true)
    b = Mappings::Fingerprint.call(headers: [ "SKU", "Qty", "Extra" ], has_header: true)
    assert_not_equal a, b
  end

  test "duplicate header labels keep position in fingerprint" do
    a = Mappings::Fingerprint.call(headers: [ "SKU", "Qty", "Qty" ], has_header: true)
    b = Mappings::Fingerprint.call(headers: [ "SKU", "Qty", "Qty" ], has_header: true)
    c = Mappings::Fingerprint.call(headers: [ "SKU", "Qty", "On Hand" ], has_header: true)
    assert_equal a, b
    assert_not_equal a, c
  end
end

