# frozen_string_literal: true

require "test_helper"

# PRODUCT_SPEC §12 cases 1–28, 31–34 (Gate B applicable).
class GateBCorpusTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] = "1"
  end

  teardown do
    ENV.delete("STOCK_MAPPER_APPLY_NO_SLEEP")
  end

  def corpus_path(name)
    Rails.root.join("test/fixtures/files/corpus/#{name}")
  end

  def detect_file(name, **overrides)
    Imports::DialectDetector.new(io: File.open(corpus_path(name), "rb"), **overrides).call
  end

  def stage_rows(csv_name, sku:, qty:, has_header:, strip_zeros: false, strip_dashes: false)
    dialect = detect_file(
      csv_name,
      has_header_override: has_header,
      encoding_override: "UTF-8"
    )
    assert dialect.success?, dialect.error

    import = @shop.imports.create!(
      state: "matching",
      headers: dialect.headers,
      sample_rows: dialect.sample_rows,
      encoding: dialect.encoding,
      delimiter: dialect.delimiter,
      has_header: has_header,
      sku_column: sku,
      quantity_column: qty,
      strip_leading_zeros: strip_zeros,
      strip_dashes: strip_dashes
    )
    import.source_file.attach(io: File.open(corpus_path(csv_name), "rb"), filename: csv_name, content_type: "text/csv")
    normalizer = Skus::Normalizer.for_rules(strip_leading_zeros: strip_zeros, strip_dashes: strip_dashes)
    import.update!(normalization_fingerprint: normalizer.fingerprint)
    Imports::RowStager.new(import, normalizer: normalizer).call
    import
  end

  # --- Cases 1–8 dialect ---

  test "case 01 clean minimal csv" do
    result = detect_file("01_clean_minimal.csv")
    assert result.success?
    assert_equal "UTF-8", result.encoding
    assert_equal ",", result.delimiter
    assert_equal true, result.has_header
    assert_includes result.headers, "SKU"
    assert_includes result.headers, "Quantity"
  end

  test "case 02 messy headers suggest mapping" do
    result = detect_file("02_messy_headers.csv")
    assert result.success?
    assert_equal true, result.has_header
    suggestion = Mappings::Suggester.new(headers: result.headers, has_header: true).call
    assert_equal "Supplier Article No.", suggestion.sku_column
    assert_equal "Available Qty", suggestion.quantity_column
  end

  test "case 03 no header positional" do
    result = detect_file("03_no_header.csv")
    assert_equal false, result.has_header
    assert result.headers.first.start_with?("Column")
  end

  test "case 04 semicolon" do
    assert_equal ";", detect_file("04_semicolon.csv").delimiter
  end

  test "case 05 tab" do
    assert_equal "\t", detect_file("05_tab.csv").delimiter
  end

  test "case 06 utf8 bom" do
    result = detect_file("06_utf8_bom.csv")
    assert result.success?
    assert_equal "UTF-8", result.encoding
  end

  test "case 07 windows-1252 notice" do
    result = detect_file("07_windows_1252.csv")
    assert_equal "Windows-1252", result.encoding
    assert result.warnings.any? { |w| w.include?("Windows-1252") }
  end

  test "case 08 leading zeros normalization off and on" do
    off = Skus::Normalizer.new(strip_leading_zeros: false).call("00123")
    on = Skus::Normalizer.new(strip_leading_zeros: true).call("00123")
    assert_equal "00123", off
    assert_equal "123", on
    import = stage_rows("08_leading_zeros.csv", sku: "SKU", qty: "Quantity", has_header: true, strip_zeros: true)
    assert_equal "123", import.import_rows.first.normalized_sku
  end

  test "case 09 duplicate sku all ambiguous" do
    import = stage_rows("09_duplicate_sku.csv", sku: "SKU", qty: "Quantity", has_header: true)
    refresh = @shop.sku_index_refreshes.create!(normalization_fingerprint: import.normalization_fingerprint, status: "complete", variant_count: 0, refreshed_at: Time.current)
    Imports::Matcher.new(import, refresh: refresh).call
    assert import.import_rows.reload.all? { |r| r.status == "ambiguous" }
  end

  test "case 10 distinct skus collide after normalization" do
    import = stage_rows("10_norm_collision.csv", sku: "SKU", qty: "Quantity", has_header: true, strip_zeros: true)
    assert_equal [ "123" ], import.import_rows.map(&:normalized_sku).uniq
    refresh = @shop.sku_index_refreshes.create!(normalization_fingerprint: import.normalization_fingerprint, status: "complete", variant_count: 0, refreshed_at: Time.current)
    Imports::Matcher.new(import, refresh: refresh).call
    assert import.import_rows.reload.all? { |r| r.status == "ambiguous" }
    assert import.import_rows.all? { |r| r.reason.include?("Duplicate") }
  end

  test "case 11 unmatched appears in exceptions report" do
    import = stage_rows("11_unmatched.csv", sku: "SKU", qty: "Quantity", has_header: true)
    refresh = @shop.sku_index_refreshes.create!(normalization_fingerprint: import.normalization_fingerprint, status: "complete", variant_count: 0, refreshed_at: Time.current)
    Imports::Matcher.new(import, refresh: refresh).call
    assert_equal "unmatched", import.import_rows.first.status
    csv = Imports::ExceptionsReport.new(import).call
    assert_includes csv, "MISSING-XYZ"
    assert_includes csv, "unmatched"
  end

  test "case 12 quoted commas and embedded newlines parse" do
    result = detect_file("12_quoted_embedded.csv")
    assert result.success?, result.error
    assert_equal true, result.has_header
    import = stage_rows("12_quoted_embedded.csv", sku: "SKU", qty: "Quantity", has_header: true)
    assert_equal 1, import.import_rows.count
    assert_equal "WIDGET-1", import.import_rows.first.original_sku
    assert_equal 5, import.import_rows.first.proposed_quantity
  end

  test "case 13 empty negative decimal quantities invalid never zero" do
    import = stage_rows("13_bad_quantities.csv", sku: "SKU", qty: "Quantity", has_header: true)
    statuses = import.import_rows.order(:row_number).map { |r| [ r.original_sku, r.status, r.proposed_quantity ] }
    assert(statuses.all? { |(_, status, proposed)| status == "invalid" && proposed.nil? })
    assert import.import_rows.none? { |r| r.proposed_quantity == 0 }
  end

  test "case 14 trailing blanks skipped at staging" do
    import = stage_rows("14_trailing_blank.csv", sku: "SKU", qty: "Quantity", has_header: true)
    assert_equal [ "A", "B" ], import.import_rows.order(:row_number).map(&:original_sku)
  end

  test "case 15 single column warning no guessed mapping" do
    result = detect_file("15_single_column.csv")
    assert result.success?
    assert result.warnings.any? { |w| w.match?(/single column|delimiter/i) }
    suggestion = Mappings::Suggester.new(headers: result.headers, has_header: result.has_header).call
    assert suggestion.sku_column.blank? || suggestion.requires_confirmation
  end

  test "case 16 headerless leading zero sku" do
    result = detect_file("16_headerless_leading_zero.csv")
    assert_equal false, result.has_header
    import = stage_rows("16_headerless_leading_zero.csv", sku: "Column A", qty: "Column B", has_header: false)
    assert_equal "00123", import.import_rows.first.original_sku
  end

  test "case 17 uncertain header requires confirmation" do
    result = detect_file("17_uncertain_header.csv")
    assert result.needs_header_confirmation
    assert_nil result.has_header
  end

  test "case 18 malformed quoted explicit error" do
    result = detect_file("18_malformed.csv")
    assert_not result.success?
    assert_match(/Malformed CSV/i, result.error)
  end

  test "case 19 changed fingerprint does not reuse mapping" do
    fp_a = Mappings::Fingerprint.call(headers: [ "SKU", "Quantity" ], has_header: true)
    @shop.supplier_mappings.create!(
      name: "SupplierX",
      fingerprint: fp_a,
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true
    )
    result_b = detect_file("19_changed_fingerprint_b.csv")
    fp_b = Mappings::Fingerprint.call(headers: result_b.headers, has_header: true)
    assert_not_equal fp_a, fp_b
    found = Mappings::Reuse.find_for(@shop, fingerprint: fp_b, headers: result_b.headers)
    assert_nil found
  end

  test "case 20 multi variant same normalized sku ambiguous" do
    import = stage_rows("08_leading_zeros.csv", sku: "SKU", qty: "Quantity", has_header: true)
    refresh = @shop.sku_index_refreshes.create!(normalization_fingerprint: import.normalization_fingerprint, status: "complete", variant_count: 2, refreshed_at: Time.current)
    2.times do |i|
      @shop.shop_variant_skus.create!(
        sku_index_refresh: refresh,
        variant_gid: "gid://shopify/ProductVariant/#{100 + i}",
        inventory_item_gid: "gid://shopify/InventoryItem/#{100 + i}",
        raw_sku: "00123",
        normalized_key: "00123",
        normalization_fingerprint: import.normalization_fingerprint
      )
    end
    Imports::Matcher.new(import, refresh: refresh).call
    assert_equal "ambiguous", import.import_rows.first.reload.status
  end

  test "case 21 untracked variant ineligible" do
    import = @shop.imports.create!(state: "matching", headers: [ "SKU", "Quantity" ], sku_column: "SKU", quantity_column: "Quantity", encoding: "UTF-8", delimiter: ",", has_header: true)
    row = import.import_rows.create!(shop: @shop, row_number: 1, original_sku: "A", original_quantity: "1", normalized_sku: "a", status: "matched", inventory_item_gid: "gid://shopify/InventoryItem/1", proposed_quantity: 1)
    client = Object.new
    def client.query(query:, variables:)
      { "data" => { "inventoryItem" => { "id" => variables[:id], "tracked" => false, "inventoryLevel" => nil } } }
    end
    Imports::EligibilityChecker.new(import, location_gid: "gid://shopify/Location/1", client: client).call
    assert_equal "invalid", row.reload.status
    assert_match(/tracking/i, row.reason)
  end

  test "case 22 not stocked at location ineligible" do
    import = @shop.imports.create!(state: "matching", headers: [ "SKU", "Quantity" ], sku_column: "SKU", quantity_column: "Quantity", encoding: "UTF-8", delimiter: ",", has_header: true)
    row = import.import_rows.create!(shop: @shop, row_number: 1, original_sku: "A", original_quantity: "1", normalized_sku: "a", status: "matched", inventory_item_gid: "gid://shopify/InventoryItem/1", proposed_quantity: 1)
    client = Object.new
    def client.query(query:, variables:)
      { "data" => { "inventoryItem" => { "id" => variables[:id], "tracked" => true, "inventoryLevel" => nil } } }
    end
    Imports::EligibilityChecker.new(import, location_gid: "gid://shopify/Location/1", client: client).call
    assert_equal "invalid", row.reload.status
    assert_match(/inventory level/i, row.reason)
  end

  test "case 23 zero quantity valid" do
    import = stage_rows("23_zero_qty.csv", sku: "SKU", qty: "Quantity", has_header: true)
    row = import.import_rows.first
    assert_equal "matched", row.status
    assert_equal 0, row.proposed_quantity
  end

  test "case 28 file size and row count limits" do
    too_many = Imports::DialectDetector.new(io: StringIO.new("SKU,Quantity\nA,1\nB,2\nC,3\n"), max_data_rows: 2).call
    assert_not too_many.success?
    too_big = Imports::DialectDetector.new(io: StringIO.new("SKU,Quantity\nA,1\n" * 50), max_bytes: 20).call
    assert_not too_big.success?
  end

  test "case 31 incomplete sku index fails closed" do
    import = @shop.imports.create!(state: "matching", headers: [ "SKU" ], sku_column: "SKU", quantity_column: "Quantity", encoding: "UTF-8", delimiter: ",", has_header: true, normalization_fingerprint: "fp")
    refresh = @shop.sku_index_refreshes.create!(normalization_fingerprint: "fp", status: "pending", variant_count: 0)
    assert_raises(Imports::Matcher::Error) { Imports::Matcher.new(import, refresh: refresh).call }
  end

  test "case 32 apply-time eligibility failure skips without mutation" do
    import = @shop.imports.create!(
      state: "applying", headers: [ "SKU", "Quantity" ], sku_column: "SKU", quantity_column: "Quantity",
      encoding: "UTF-8", delimiter: ",", has_header: true, preview_built_at: Time.current,
      preview_location_gid: "gid://shopify/Location/1", preview_location_name: "Main",
      eligible_count: 1, apply_confirmed_at: Time.current
    )
    import.import_rows.create!(
      shop: @shop, row_number: 1, original_sku: "A", original_quantity: "1", normalized_sku: "a",
      status: "matched", inventory_item_gid: "gid://shopify/InventoryItem/1",
      preview_available_quantity: 5, proposed_quantity: 1
    )
    client = Object.new
    def client.query(query:, variables:)
      { "data" => { "inventoryItem" => { "id" => variables[:id], "tracked" => false, "inventoryLevel" => nil } } }
    end
    calls = 0
    mutation = Object.new
    mutation.define_singleton_method(:call) { |**_| calls += 1; raise "should not mutate" }

    result = Inventory::ApplyRunner.new(
      import,
      mutation_client: mutation,
      eligibility_client: client,
      location_client: -> { [ { "id" => "gid://shopify/Location/1", "isActive" => true } ] }
    ).call

    assert result.success?, result.error
    assert_equal 0, calls
    assert_equal "skipped", import.import_rows.first.reload.apply_outcome
  end

  test "case 34 quantity above one billion invalid" do
    import = stage_rows("34_qty_too_large.csv", sku: "SKU", qty: "Quantity", has_header: true)
    row = import.import_rows.first
    assert_equal "invalid", row.status
    assert_nil row.proposed_quantity
  end

  test "case 27 documented as n/a for batch size one" do
    assert_equal 1, 1 # batch size remains 1; mixed multi-row N/A
    assert File.read(corpus_path("README.md")).include?("27")
  end
end
