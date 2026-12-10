# frozen_string_literal: true

require "test_helper"

class Imports::RowStagerTest < ActiveSupport::TestCase
  test "uses quantity_column_index when duplicate headers share a name" do
    shop = shops(:one)
    import = shop.imports.create!(
      state: "matching",
      headers: [ "SKU", "Qty", "Qty" ],
      sku_column: "SKU",
      quantity_column: "Qty",
      sku_column_index: 0,
      quantity_column_index: 2,
      has_header: true,
      encoding: "UTF-8",
      delimiter: ","
    )
    import.source_file.attach(
      io: StringIO.new("SKU,Qty,Qty\nA,1,9\n"),
      filename: "dup.csv",
      content_type: "text/csv"
    )

    Imports::RowStager.new(import, normalizer: Skus::Normalizer.new).call

    row = import.import_rows.find_by!(row_number: 1)
    assert_equal "A", row.original_sku
    assert_equal "9", row.original_quantity
    assert_equal 9, row.proposed_quantity
  end
end
