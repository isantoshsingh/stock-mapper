# frozen_string_literal: true

require "test_helper"

class Inventory::OutcomeClassifierTest < ActiveSupport::TestCase
  test "classifies http 503 as unknown" do
    result = Inventory::OutcomeClassifier.call(
      Inventory::MutationClient::Response.new(body: nil, http_error: 503)
    )
    assert_equal :unknown, result.classification
  end

  test "classifies http 401 as auth_refresh" do
    result = Inventory::OutcomeClassifier.call(
      Inventory::MutationClient::Response.new(body: nil, http_error: 401)
    )
    assert_equal :auth_refresh, result.classification
  end

  test "classifies http 429 as transient" do
    result = Inventory::OutcomeClassifier.call(
      Inventory::MutationClient::Response.new(body: nil, http_error: 429)
    )
    assert_equal :transient, result.classification
  end

  test "classifies top-level ACCESS_DENIED missing scope as failed" do
    result = Inventory::OutcomeClassifier.call(
      Inventory::MutationClient::Response.new(
        body: {
          "errors" => [
            {
              "message" => "Access denied for inventorySetQuantities field. Required access: `write_inventory` access scope.",
              "extensions" => { "code" => "ACCESS_DENIED" }
            }
          ]
        }
      )
    )
    assert_equal :failed, result.classification
  end

  test "classifies top-level ACCESS_DENIED without required-access wording as failed" do
    result = Inventory::OutcomeClassifier.call(
      Inventory::MutationClient::Response.new(
        body: {
          "errors" => [
            {
              "message" => "Access denied for inventorySetQuantities field.",
              "extensions" => { "code" => "ACCESS_DENIED" }
            }
          ]
        }
      )
    )
    assert_equal :failed, result.classification
  end

  test "classifies userErrors ACCESS_DENIED as failed" do
    result = Inventory::OutcomeClassifier.call(
      Inventory::MutationClient::Response.new(
        body: {
          "data" => {
            "inventorySetQuantities" => {
              "userErrors" => [
                { "code" => "ACCESS_DENIED", "message" => "Access denied for write_inventory." }
              ]
            }
          }
        }
      )
    )
    assert_equal :failed, result.classification
  end

  test "THROTTLED includes restore-rate retry_after_seconds" do
    result = Inventory::OutcomeClassifier.call(
      Inventory::MutationClient::Response.new(
        body: {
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
      )
    )

    assert_equal :transient, result.classification
    assert_in_delta 0.2, result.retry_after_seconds, 0.0001 # 10/100 + 0.1 safety
  end

  test "THROTTLED without cost leaves retry_after_seconds nil" do
    result = Inventory::OutcomeClassifier.call(
      Inventory::MutationClient::Response.new(
        body: {
          "errors" => [
            { "message" => "Throttled", "extensions" => { "code" => "THROTTLED" } }
          ]
        }
      )
    )

    assert_equal :transient, result.classification
    assert_nil result.retry_after_seconds
  end
end
