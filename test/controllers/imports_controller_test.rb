# frozen_string_literal: true

require "test_helper"

class ImportsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @shop = shops(:one)
    @other = shops(:two)
    authenticate_as(@shop)
  end

  test "upload requires authentication" do
    AuthenticatedController.any_instance.unstub(:activate_shopify_session)
    AuthenticatedController.any_instance.unstub(:current_shopify_domain)
    AuthenticatedController.any_instance.unstub(:shopify_id_token)
    AuthenticatedController.any_instance.unstub(:jwt_payload)

    csv = Tempfile.new([ "unauth", ".csv" ])
    csv.write("SKU,Quantity\nA,1\n")
    csv.rewind

    post imports_path,
      params: { file: Rack::Test::UploadedFile.new(csv.path, "text/csv", original_filename: "unauth.csv") }

    assert_response :redirect
  ensure
    csv&.close!
  end

  test "new upload page uses a visible drop zone" do
    get new_import_path, headers: auth_headers
    assert_response :success
    assert_select "form#csv-upload-form[novalidate]"
    assert_select "s-drop-zone[name=file][label='CSV file']"
    assert_select "[data-authenticated-upload-target=filename]", text: "No file selected"
    assert_select "s-button[type=submit][data-authenticated-upload-target=submit]", text: "Upload and detect dialect"
    assert_select "input[type=file]", count: 0
  end

  test "create uploads csv for the authenticated shop only" do
    csv = Tempfile.new([ "clean", ".csv" ])
    csv.write("SKU,Quantity\nA,1\n")
    csv.rewind

    assert_difference -> { @shop.imports.count }, 1 do
      assert_no_difference -> { @other.imports.count } do
        post imports_path,
          params: { file: Rack::Test::UploadedFile.new(csv.path, "text/csv", original_filename: "clean.csv") },
          headers: auth_headers
      end
    end

    assert_response :redirect
    import = @shop.imports.order(:id).last
    assert import.source_file.attached?
    assert_equal @shop.id, import.shop_id
  ensure
    csv.close!
  end

  test "show is shop-scoped and rejects another shop import id" do
    other_import = @other.imports.create!(
      state: "awaiting_mapping",
      headers: [ "SKU", "Quantity" ],
      sample_rows: [ [ "A", "1" ] ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true
    )

    get import_path(other_import), headers: auth_headers
    assert_response :not_found
  end

  test "show allows access to own import" do
    own = @shop.imports.create!(
      state: "awaiting_mapping",
      headers: [ "SKU", "Quantity" ],
      sample_rows: [ [ "A", "1" ] ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      original_filename: "own.csv"
    )

    get import_path(own), headers: auth_headers
    assert_response :success
    assert_match(/own\.csv|Dialect|Encoding/, response.body)
  end

  test "preview show abbreviates variant gid and paginates past 200" do
    import = @shop.imports.create!(
      state: "preview_ready",
      headers: [ "SKU", "Quantity" ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      preview_built_at: Time.current,
      preview_location_gid: "gid://shopify/Location/1",
      preview_location_name: "Main",
      matched_count: 201,
      unmatched_count: 0,
      ambiguous_count: 0,
      invalid_count: 0,
      eligible_count: 201,
      distinct_sku_count: 201
    )
    201.times do |i|
      import.import_rows.create!(
        shop: @shop,
        row_number: i + 1,
        original_sku: "SKU#{i + 1}",
        original_quantity: "1",
        normalized_sku: "sku#{i + 1}",
        status: "matched",
        product_title: "Product #{i + 1}",
        variant_title: "Default",
        variant_gid: "gid://shopify/ProductVariant/#{10_000 + i}",
        preview_available_quantity: 0,
        proposed_quantity: 1
      )
    end

    get import_path(import), headers: auth_headers
    assert_response :success
    assert_includes @response.body, "matched 201"
    assert_includes @response.body, "Showing 200 of 201 rows"
    assert_includes @response.body, "Load more"
    assert_includes @response.body, 'title="gid://shopify/ProductVariant/10000"'
    assert_includes @response.body, ">10000<"
    assert_not_includes @response.body, ">10200<"

    get import_path(import, rows: 400), headers: auth_headers
    assert_response :success
    assert_includes @response.body, "Showing 201 of 201 rows"
    assert_not_includes @response.body, "Load more"
    assert_includes @response.body, ">10200<"
  end

  test "confirm_header is shop-scoped" do
    other_import = @other.imports.create!(
      state: "awaiting_header_confirmation",
      headers: [ "Column A", "Column B" ],
      sample_rows: [ [ "Item Code", "On Hand" ], [ "W1", "1" ] ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: nil,
      header_confirmation_required: true
    )

    patch confirm_header_import_path(other_import),
      params: { has_header: true },
      headers: auth_headers
    assert_response :not_found
  end

  test "update_mapping treats missing normalization checkboxes as false" do
    import = @shop.imports.create!(
      state: "awaiting_mapping",
      headers: [ "SKU", "Quantity" ],
      sample_rows: [ [ "A", "1" ] ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      original_filename: "map.csv"
    )

    assert_enqueued_with(job: Imports::BuildPreviewJob) do
      patch mapping_import_path(import),
        params: {
          supplier_name: "Acme",
          sku_column_index: "0",
          quantity_column_index: "1"
        },
        headers: auth_headers
    end

    assert_response :redirect
    import.reload
    assert_equal "mapped", import.state
    assert_equal 0, import.sku_column_index
    assert_equal 1, import.quantity_column_index
    assert_equal false, import.strip_leading_zeros
    assert_equal false, import.strip_dashes
  end
end
