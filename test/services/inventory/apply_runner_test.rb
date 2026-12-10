# frozen_string_literal: true

require "test_helper"

class Inventory::ApplyRunnerTest < ActiveSupport::TestCase
  class MutationStub
    def initialize(responses)
      @responses = responses
      @calls = 0
      @keys = []
    end

    attr_reader :keys, :calls

    def call(input:, idempotency_key:)
      @keys << idempotency_key
      @calls += 1
      body = @responses.shift || { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
      case body
      when :network
        Inventory::MutationClient::Response.new(body: nil, network_error: "timeout")
      when Integer
        Inventory::MutationClient::Response.new(body: nil, http_error: body, network_error: nil)
      when Inventory::MutationClient::Response
        body
      else
        Inventory::MutationClient::Response.new(body: body)
      end
    end
  end

  class EligibilityOk
    def query(query:, variables:)
      {
        "data" => {
          "inventoryItem" => {
            "id" => variables[:id],
            "tracked" => true,
            "inventoryLevel" => {
              "id" => "lvl",
              "quantities" => [ { "name" => "available", "quantity" => 3 } ]
            }
          }
        }
      }
    end
  end

  class LocationOk
    def call
      [ { "id" => "gid://shopify/Location/1", "isActive" => true, "name" => "Main Warehouse" } ]
    end
  end

  class LocationEmpty
    def call
      []
    end
  end

  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "applying",
      headers: [ "SKU", "Quantity" ],
      sku_column: "SKU",
      quantity_column: "Quantity",
      has_header: true,
      encoding: "UTF-8",
      delimiter: ",",
      supplier_name: "Acme",
      preview_built_at: Time.current,
      preview_location_gid: "gid://shopify/Location/1",
      preview_location_name: "Main Warehouse",
      eligible_count: 1,
      apply_confirmed_at: Time.current,
      matched_count: 1
    )
    @row = @import.import_rows.create!(
      shop: @shop,
      row_number: 1,
      original_sku: "SKU1",
      original_quantity: "9",
      normalized_sku: "sku1",
      status: "matched",
      inventory_item_gid: "gid://shopify/InventoryItem/10",
      variant_gid: "gid://shopify/ProductVariant/10",
      preview_available_quantity: 3,
      proposed_quantity: 9
    )
    ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] = "1"
  end

  teardown do
    ENV.delete("STOCK_MAPPER_APPLY_NO_SLEEP")
  end

  test "applies with batch size 1 using persisted compare quantity and idempotency key" do
    mutation = MutationStub.new([
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert result.success?, result.error
    @row.reload
    assert_equal "applied", @row.apply_outcome
    batch = @import.sync_batches.first
    assert_equal 1, batch.payload.dig("quantities")&.size
    assert_equal 3, batch.payload.dig("quantities", 0, "changeFromQuantity")
    assert_equal 9, batch.payload.dig("quantities", 0, "quantity")
    assert_equal "available", batch.payload["name"]
    assert_equal "correction", batch.payload["reason"]
    assert_match(%r{\Agid://stock-mapper/SyncBatch/\d+\z}, batch.reference_document_uri)
    assert_equal batch.idempotency_key, mutation.keys.first
    assert_equal ShopifyApp.configuration.api_version, result.sync_log.api_version
    assert_equal "2026-10", result.sync_log.api_version
  end

  test "persists acting_user on sync log when provided" do
    mutation = MutationStub.new([
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new,
      acting_user: "42001"
    ).call

    assert result.success?, result.error
    assert_equal "42001", result.sync_log.acting_user
  end

  test "conflicts are terminal and not retried with a new key" do
    mutation = MutationStub.new([
      {
        "data" => {
          "inventorySetQuantities" => {
            "userErrors" => [ { "code" => "CHANGE_FROM_QUANTITY_STALE", "message" => "stale" } ]
          }
        }
      }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert result.success?
    @row.reload
    assert_equal "conflict", @row.apply_outcome
    assert_equal 1, mutation.calls
    assert_equal 1, mutation.keys.uniq.size
  end

  test "unknown network outcomes retry with the same idempotency key" do
    mutation = MutationStub.new([
      :network,
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert result.success?, result.error
    assert_equal 2, mutation.calls
    assert_equal 1, mutation.keys.uniq.size
    assert_equal "applied", @row.reload.apply_outcome
  end

  test "does not apply unless import is in applying state" do
    @import.update!(state: "preview_ready")
    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: MutationStub.new([]),
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call
    assert_not result.success?
    assert_equal "preview_ready", @import.reload.state
  end

  test "http 503 retries same key then needs reconciliation after max attempts" do
    mutation = MutationStub.new(Array.new(Inventory::ApplyRunner::MAX_ATTEMPTS_PER_BATCH, 503))

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert_not result.success?
    batch = @import.sync_batches.first
    assert_equal "needs_reconciliation", batch.state
    assert_equal "needs_reconciliation", @row.reload.apply_outcome
    assert_equal "needs_reconciliation", @import.reload.state
    assert_equal Inventory::ApplyRunner::MAX_ATTEMPTS_PER_BATCH, mutation.calls
    assert_equal 1, mutation.keys.uniq.size
    assert_not @import.can_apply?
  end


  test "location inactive resets import out of applying" do
    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: MutationStub.new([]),
      eligibility_client: EligibilityOk.new,
      location_client: LocationEmpty.new
    ).call

    assert_not result.success?
    assert_equal "preview_ready", @import.reload.state
    assert_match(/no longer active/i, result.error)
  end

  test "retry apply continues batch_sequence after prior batches exist" do
    sync_log = @import.sync_logs.create!(
      shop: @shop,
      supplier_name: "Acme",
      api_version: "2026-10",
      location_gid: @import.preview_location_gid,
      location_name: @import.preview_location_name,
      normalization_rules: {},
      counts: {},
      started_at: Time.current,
      finished_at: Time.current
    )
    sync_log.sync_batches.create!(
      shop: @shop,
      import: @import,
      import_row: @row,
      batch_sequence: 1,
      idempotency_key: SecureRandom.uuid,
      reference_document_uri: "gid://stock-mapper/SyncBatch/old",
      api_version: "2026-10",
      payload: {},
      state: "failed"
    )
    @row.update!(apply_outcome: nil, sync_batch_id: nil)

    mutation = MutationStub.new([
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert result.success?, result.error
    new_batch = @import.sync_batches.order(:batch_sequence).last
    assert_equal 2, new_batch.batch_sequence
    assert_equal "applied", @row.reload.apply_outcome
  end

  test "re-apply reuses stuck sending batch idempotency key" do
    sync_log = @import.sync_logs.create!(
      shop: @shop,
      supplier_name: "Acme",
      api_version: "2026-10",
      location_gid: @import.preview_location_gid,
      location_name: @import.preview_location_name,
      normalization_rules: {},
      counts: {},
      started_at: Time.current
    )
    key = SecureRandom.uuid
    batch = sync_log.sync_batches.create!(
      shop: @shop,
      import: @import,
      import_row: @row,
      batch_sequence: 1,
      idempotency_key: key,
      reference_document_uri: "gid://stock-mapper/SyncBatch/1",
      api_version: "2026-10",
      payload: {
        "name" => "available",
        "reason" => "correction",
        "referenceDocumentUri" => "gid://stock-mapper/SyncBatch/1",
        "quantities" => [
          {
            "inventoryItemId" => @row.inventory_item_gid,
            "locationId" => @import.preview_location_gid,
            "quantity" => 9,
            "changeFromQuantity" => 3
          }
        ]
      },
      state: "sending",
      attempts: 1,
      first_sent_at: Time.current
    )
    @row.update!(sync_batch: batch)

    mutation = MutationStub.new([
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert result.success?, result.error
    assert_equal [ key ], mutation.keys
    assert_equal 1, @import.sync_batches.count
    assert_equal "applied", @row.reload.apply_outcome
  end

  test "needs_reconciliation on first row halts remaining eligible rows" do
    row2 = @import.import_rows.create!(
      shop: @shop,
      row_number: 2,
      original_sku: "SKU2",
      original_quantity: "4",
      normalized_sku: "sku2",
      status: "matched",
      inventory_item_gid: "gid://shopify/InventoryItem/11",
      variant_gid: "gid://shopify/ProductVariant/11",
      preview_available_quantity: 1,
      proposed_quantity: 4
    )
    @import.update!(eligible_count: 2)

    mismatch = {
      "data" => {
        "inventorySetQuantities" => {
          "userErrors" => [ { "code" => "IDEMPOTENCY_KEY_PARAMETER_MISMATCH", "message" => "mismatch" } ]
        }
      }
    }
    mutation = MutationStub.new([ mismatch, { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } } ])

    result = nil
    assert_enqueued_with(job: Inventory::ReconcileJob) do
      result = Inventory::ApplyRunner.new(
        @import,
        mutation_client: mutation,
        eligibility_client: EligibilityOk.new,
        location_client: LocationOk.new
      ).call
    end

    assert_not result.success?
    assert_equal "needs_reconciliation", @import.reload.state
    assert_equal "needs_reconciliation", @row.reload.apply_outcome
    assert_nil row2.reload.apply_outcome
    assert_equal 1, mutation.calls
    key = @import.sync_batches.first.idempotency_key
    payload = @import.sync_batches.first.payload.deep_dup

    @import.update!(state: "preview_ready", eligible_count: 1)
    assert_not @import.can_apply?

    assert_equal key, @import.sync_batches.first.reload.idempotency_key
    assert_equal payload, @import.sync_batches.first.payload
  end

  test "http 401 refreshes token once then same-key retries" do
    refreshes = 0
    refresher = ->(_shop) { refreshes += 1 }
    mutation = MutationStub.new([
      401,
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new,
      token_refresher: refresher
    ).call

    assert result.success?, result.error
    assert_equal 1, refreshes
    assert_equal 2, mutation.calls
    assert_equal 1, mutation.keys.uniq.size
    assert_equal "applied", @row.reload.apply_outcome
  end

  test "top-level GraphQL ACCESS_DENIED is terminal without token refresh" do
    refreshes = 0
    refresher = ->(_shop) { refreshes += 1 }
    denied = {
      "errors" => [
        {
          "message" => "Access denied for inventorySetQuantities field. Required access: `write_inventory` access scope.",
          "extensions" => { "code" => "ACCESS_DENIED" }
        }
      ]
    }
    mutation = MutationStub.new([
      denied,
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new,
      token_refresher: refresher
    ).call

    assert_equal 0, refreshes
    assert_equal 1, mutation.calls
    assert_equal "failed", @row.reload.apply_outcome
  end

  test "userErrors ACCESS_DENIED is terminal without token refresh" do
    refreshes = 0
    refresher = ->(_shop) { refreshes += 1 }
    mutation = MutationStub.new([
      {
        "data" => {
          "inventorySetQuantities" => {
            "userErrors" => [
              { "code" => "ACCESS_DENIED", "message" => "Access denied for write_inventory." }
            ]
          }
        }
      }
    ])

    Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new,
      token_refresher: refresher
    ).call

    assert_equal 0, refreshes
    assert_equal 1, mutation.calls
    assert_equal "failed", @row.reload.apply_outcome
  end

  test "http 401 refresh failure is terminal without eight retries" do
    refresher = ->(_shop) { raise "refresh blew up" }
    mutation = MutationStub.new([ 401, 401, 401, 401, 401, 401, 401, 401 ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new,
      token_refresher: refresher
    ).call

    assert result.success? || result.error.present?
    assert_equal 1, mutation.calls
    assert_equal "failed", @row.reload.apply_outcome
    assert_not_equal "needs_reconciliation", @row.apply_outcome
  end

  test "INTERNAL_SERVER_ERROR retries same key then can succeed" do
    mutation = MutationStub.new([
      { "errors" => [ { "message" => "boom", "extensions" => { "code" => "INTERNAL_SERVER_ERROR" } } ] },
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert result.success?, result.error
    assert_equal 2, mutation.calls
    assert_equal 1, mutation.keys.uniq.size
  end

  test "THROTTLED retries same key then can succeed" do
    mutation = MutationStub.new([
      { "errors" => [ { "message" => "Throttled", "extensions" => { "code" => "THROTTLED" } } ] },
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert result.success?, result.error
    assert_equal 2, mutation.calls
    assert_equal 1, mutation.keys.uniq.size
  end

  test "THROTTLED uses restore-rate backoff before same-key retry" do
    ENV.delete("STOCK_MAPPER_APPLY_NO_SLEEP")
    slept = []
    Inventory::ApplyRunner.any_instance.stubs(:sleep).with { |seconds| slept << seconds; true }

    throttled = {
      "errors" => [
        {
          "message" => "Throttled",
          "extensions" => {
            "code" => "THROTTLED",
            "cost" => {
              "requestedQueryCost" => 10,
              "throttleStatus" => {
                "maximumAvailable" => 2000,
                "currentlyAvailable" => 0,
                "restoreRate" => 100
              }
            }
          }
        }
      ]
    }
    mutation = MutationStub.new([
      throttled,
      { "data" => { "inventorySetQuantities" => { "userErrors" => [] } } }
    ])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert result.success?, result.error
    assert_equal 2, mutation.calls
    assert_equal 1, mutation.keys.uniq.size
    assert_equal 1, slept.size
    # 10/100 + 0.1 = 0.2, plus up to 25% jitter, floored at 0.25 by sleep_backoff.
    assert_operator slept.first, :>=, 0.25
    assert_operator slept.first, :<=, 0.25 * 1.25 + 0.0001
  ensure
    ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] = "1"
    Inventory::ApplyRunner.any_instance.unstub(:sleep)
  end

  test "transient eligibility throttle does not skip the row" do
    throttle = Object.new
    def throttle.query(query:, variables:)
      { "errors" => [ { "message" => "Throttled", "extensions" => { "code" => "THROTTLED" } } ] }
    end
    mutation = MutationStub.new([])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: throttle,
      location_client: LocationOk.new
    ).call

    assert_not result.success?
    assert_equal "preview_ready", @import.reload.state
    assert_nil @row.reload.apply_outcome
    assert_equal 0, mutation.calls
    assert @row.eligible_for_apply?
  end

  test "abandoned uncertain batch is not rebatched with a new key" do
    sync_log = @import.sync_logs.create!(
      shop: @shop,
      supplier_name: "Acme",
      api_version: "2026-10",
      location_gid: "gid://shopify/Location/1",
      location_name: "Main Warehouse",
      normalization_rules: {},
      counts: {},
      started_at: Time.current
    )
    batch = sync_log.sync_batches.create!(
      shop: @shop,
      import: @import,
      import_row: @row,
      batch_sequence: 1,
      idempotency_key: SecureRandom.uuid,
      reference_document_uri: "gid://stock-mapper/SyncBatch/1",
      api_version: "2026-10",
      payload: {},
      state: "needs_reconciliation_abandoned",
      error_message: "Shop uninstalled during apply"
    )
    @row.update!(sync_batch: batch)
    mutation = MutationStub.new([])

    result = Inventory::ApplyRunner.new(
      @import,
      mutation_client: mutation,
      eligibility_client: EligibilityOk.new,
      location_client: LocationOk.new
    ).call

    assert_not result.success?
    assert_equal "needs_reconciliation", @import.reload.state
    assert_equal 1, @import.sync_batches.count
    assert_equal batch.idempotency_key, @import.sync_batches.first.idempotency_key
    assert_equal 0, mutation.calls
  end
end
