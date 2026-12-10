# frozen_string_literal: true

require "test_helper"

class ImportsApplyControllerTest < ActionDispatch::IntegrationTest
  setup do
    @shop = shops(:one)
    authenticate_as(@shop)
    @import = @shop.imports.create!(
      state: "preview_ready",
      headers: [ "SKU", "Quantity" ],
      sku_column: "SKU",
      quantity_column: "Quantity",
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      preview_built_at: Time.current,
      preview_location_gid: "gid://shopify/Location/1",
      preview_location_name: "Main Warehouse",
      eligible_count: 1,
      matched_count: 1
    )
  end

  test "apply requires explicit confirmation" do
    post apply_import_path(@import), headers: auth_headers
    assert_redirected_to import_path(@import)
    assert_match(/confirmation/i, flash[:alert])
    assert_nil @import.reload.apply_confirmed_at
  end

  test "apply preview shows confirmation modal with row count and location" do
    get import_path(@import), headers: auth_headers
    assert_response :success
    assert_includes @response.body, 'id="apply-confirm-modal"'
    assert_includes @response.body, "Confirm inventory apply"
    assert_includes @response.body, @import.preview_location_name
    assert_includes @response.body, "Apply #{@import.eligible_count} updates"
    assert_includes @response.body, 'name="confirm_apply"'
    assert_not_includes @response.body, 'type="checkbox" name="confirm_apply"'
    # Primary confirm must remain a real submit (Polaris drops submit when commandFor is set).
    assert_match(%r{slot="primary-action"[^>]*type="submit"}m, @response.body)
    primary = @response.body[%r{<s-button[^>]*slot="primary-action"[^>]*>}m]
    assert_not_nil primary
    assert_not_includes primary, "commandFor"
    assert_not_includes primary, 'command="--hide"'
  end

  test "apply enqueues job when confirmed" do
    AuthenticatedController.any_instance.stubs(:jwt_shopify_user_id).returns(42_001)
    assert_enqueued_with(job: Inventory::ApplyJob, args: [ @import.id, { acting_user: "42001" } ]) do
      post apply_import_path(@import), params: { confirm_apply: "true" }, headers: auth_headers
    end
    assert_equal "applying", @import.reload.state
    assert_not_nil @import.apply_confirmed_at
  end

  test "applied import offers authenticated sync log download" do
    @import.update!(state: "applied")
    sync_log = @import.sync_logs.create!(
      shop: @shop,
      supplier_name: "Acme",
      api_version: "2026-10",
      location_gid: "gid://shopify/Location/1",
      location_name: "Main",
      normalization_rules: {},
      counts: { "applied" => 1 },
      acting_user: "99",
      started_at: Time.current,
      finished_at: Time.current
    )
    sync_log.sync_log_rows.create!(
      row_number: 1,
      original_sku: "SKU1",
      original_quantity: "2",
      status: "applied",
      reason: nil,
      variant_gid: "gid://shopify/ProductVariant/1"
    )

    get import_path(@import), headers: auth_headers
    assert_response :success
    assert_includes @response.body, sync_log_report_import_path(@import)
    assert_includes @response.body, "Download sync log"
    assert_includes @response.body, "authenticated-download"

    get sync_log_report_import_path(@import), headers: auth_headers
    assert_response :success
    assert_equal "text/csv", @response.media_type
    assert_match(/charset=utf-8/i, @response.get_header("Content-Type").to_s)
    assert_includes @response.body, @shop.shopify_domain
    assert_includes @response.body, "SKU1"
    assert_includes @response.body, "99"
  end

  test "apply rejects duplicate claim" do
    assert @import.claim_applying!
    post apply_import_path(@import), params: { confirm_apply: "true" }, headers: auth_headers
    assert_redirected_to import_path(@import)
    assert_match(/not available|already in progress/i, flash[:alert])
    assert_no_enqueued_jobs only: Inventory::ApplyJob
  end

  test "preview enqueues background job" do
    @import.update!(state: "matching_failed", sku_column: "SKU", quantity_column: "Quantity")
    assert_enqueued_with(job: Imports::BuildPreviewJob) do
      post preview_import_path(@import), headers: auth_headers
    end
    assert_equal "matching", @import.reload.state
  end

  test "reconcile enqueues job when import needs reconciliation" do
    @import.update!(state: "needs_reconciliation")
    assert_enqueued_with(job: Inventory::ReconcileJob) do
      post reconcile_import_path(@import), headers: auth_headers
    end
    assert_redirected_to import_path(@import)
  end

  test "reconcile rejects imports not awaiting reconciliation" do
    post reconcile_import_path(@import), headers: auth_headers
    assert_redirected_to import_path(@import)
    assert_match(/only available/i, flash[:alert])
    assert_no_enqueued_jobs only: Inventory::ReconcileJob
  end
end
