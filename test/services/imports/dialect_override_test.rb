# frozen_string_literal: true

require "test_helper"

class Imports::DialectOverrideTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
  end

  test "persists encoding and delimiter overrides and re-parses" do
    file = uploaded_file("SKU;Quantity\nA;1\n", "semi.csv")
    create = Imports::Creator.new(@shop, uploaded_file: file).call
    assert create.success?, create.error
    import = create.import

    result = Imports::DialectOverride.new(import, encoding: "UTF-8", delimiter: ";").call
    assert result.success?, result.error
    import.reload

    assert_equal "UTF-8", import.encoding
    assert_equal ";", import.delimiter
    assert_includes import.headers, "SKU"
    assert_equal true, import.has_header
  end

  test "rejects invalid delimiter override" do
    file = uploaded_file("SKU,Quantity\nA,1\n", "clean.csv")
    import = Imports::Creator.new(@shop, uploaded_file: file).call.import

    result = Imports::DialectOverride.new(import, encoding: "UTF-8", delimiter: ":").call
    assert_not result.success?
    assert_match(/Unsupported delimiter/i, result.error)
  end
end
