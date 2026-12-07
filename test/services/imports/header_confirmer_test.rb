# frozen_string_literal: true

require "test_helper"

class Imports::HeaderConfirmerTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
  end

  test "corpus 17 promotes first logical row to headers when merchant confirms header" do
    # No alias dictionary hits and non-numeric first row => uncertain header.
    csv = "Colour,Warehouse Bin,Notes\nWIDGET-1,4,x\nWIDGET-2,5,y\n"
    import = create_uncertain_import(csv)

    assert_equal "awaiting_header_confirmation", import.state
    assert import.headers.first.start_with?("Column"), "expected positional labels before confirmation"

    Imports::HeaderConfirmer.new(import, has_header: true).call
    import.reload

    assert_equal true, import.has_header
    assert_equal [ "Colour", "Warehouse Bin", "Notes" ], import.headers
    assert_equal [ "WIDGET-1", "4", "x" ], import.sample_rows.first
    assert_equal 2, import.estimated_data_rows
    assert_equal "awaiting_mapping", import.state
    assert_not_nil import.mapping_fingerprint
  end

  test "corpus 17 keeps positional labels when merchant denies header" do
    csv = "Colour,Warehouse Bin\nWIDGET-1,4\n"
    import = create_uncertain_import(csv)

    Imports::HeaderConfirmer.new(import, has_header: false).call
    import.reload

    assert_equal false, import.has_header
    assert_equal [ "Column A", "Column B" ], import.headers
    assert_equal [ "Colour", "Warehouse Bin" ], import.sample_rows.first
    assert_equal 2, import.estimated_data_rows
  end

  test "rejects nil header confirmation" do
    import = create_uncertain_import("Colour,Warehouse Bin\nWIDGET-1,4\n")
    error = assert_raises(Imports::HeaderConfirmer::Error) do
      Imports::HeaderConfirmer.new(import, has_header: nil).call
    end
    assert_match(/header row/i, error.message)
    assert_equal "awaiting_header_confirmation", import.reload.state
  end

  private

  def create_uncertain_import(csv)
    result = Imports::Creator.new(@shop, uploaded_file: uploaded_file(csv, "uncertain.csv")).call
    assert result.success?, result.error
    import = result.import
    assert_equal "awaiting_header_confirmation", import.state
    import
  end
end
