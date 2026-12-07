# frozen_string_literal: true

require "test_helper"

class Imports::CreatorTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
  end

  test "creates import and detects dialect for clean csv" do
    file = uploaded_file("SKU,Quantity\nA,1\n", "clean.csv")
    result = Imports::Creator.new(@shop, uploaded_file: file).call

    assert result.success?, result.error
    assert_equal "awaiting_mapping", result.import.state
    assert_equal true, result.import.has_header
    assert result.import.source_file.attached?
  end

  test "rejects unsupported extension" do
    file = uploaded_file("data", "notes.pdf", content_type: "application/pdf")
    result = Imports::Creator.new(@shop, uploaded_file: file).call
    assert_not result.success?
    assert_match(/Only \.csv and \.txt/, result.error)
  end

  test "rejects files over configured max upload bytes" do
    previous = Rails.configuration.x.stock_mapper.max_upload_bytes
    Rails.configuration.x.stock_mapper.max_upload_bytes = 32

    file = uploaded_file("SKU,Quantity\nABCDEFGHIJKLMNOPQRSTUVWXYZ,1\n", "big.csv")
    result = Imports::Creator.new(@shop, uploaded_file: file).call

    assert_not result.success?
    assert_match(/maximum size/i, result.error)
  ensure
    Rails.configuration.x.stock_mapper.max_upload_bytes = previous
  end

  test "rejects files over configured max data rows" do
    previous = Rails.configuration.x.stock_mapper.max_data_rows
    Rails.configuration.x.stock_mapper.max_data_rows = 2

    csv = ([ "SKU,Quantity" ] + [ "A,1", "B,2", "C,3" ]).join("\n")
    result = Imports::Creator.new(@shop, uploaded_file: uploaded_file(csv, "rows.csv")).call

    assert_not result.success?
    assert_match(/maximum of 2 data rows/i, result.error)
  ensure
    Rails.configuration.x.stock_mapper.max_data_rows = previous
  end

  test "reuses mapping when fingerprint matches" do
    headers = [ "SKU", "Quantity" ]
    fingerprint = Mappings::Fingerprint.call(headers: headers, has_header: true)
    @shop.supplier_mappings.create!(
      name: "Acme",
      fingerprint: fingerprint,
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true,
      encoding: "UTF-8",
      delimiter: ","
    )

    file = uploaded_file("SKU,Quantity\nA,1\n", "clean.csv")
    result = Imports::Creator.new(@shop, uploaded_file: file).call

    assert result.success?
    assert_equal "mapped", result.import.state
    assert_equal true, result.import.mapping_reused
    assert_equal "Acme", result.import.supplier_name
  end

  test "changed headers do not reuse mapping" do
    fingerprint = Mappings::Fingerprint.call(headers: [ "SKU", "Quantity" ], has_header: true)
    @shop.supplier_mappings.create!(
      name: "Acme",
      fingerprint: fingerprint,
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true
    )

    file = uploaded_file("SKU,Qty,Extra\nA,1,x\n", "changed.csv")
    result = Imports::Creator.new(@shop, uploaded_file: file).call

    assert result.success?
    assert_equal "awaiting_mapping", result.import.state
    assert_equal false, result.import.mapping_reused
  end
end
