# frozen_string_literal: true

require "test_helper"

class HelpControllerTest < ActionDispatch::IntegrationTest
  setup do
    @shop = shops(:one)
    authenticate_as(@shop)
  end

  test "show requires authentication" do
    AuthenticatedController.any_instance.unstub(:activate_shopify_session)
    AuthenticatedController.any_instance.unstub(:current_shopify_domain)
    AuthenticatedController.any_instance.unstub(:current_shopify_session)
    AuthenticatedController.any_instance.unstub(:shopify_id_token)
    AuthenticatedController.any_instance.unstub(:jwt_payload)
    AuthenticatedController.any_instance.unstub(:jwt_shopify_domain)

    get help_path
    assert_redirected_to "/login"
  end

  test "show covers F13 help topics" do
    get help_path, headers: auth_headers
    assert_response :success
    assert_includes @response.body, "Help"
    assert_includes @response.body, "Normalization"
    assert_includes @response.body, "Mapping reuse"
    assert_includes @response.body, "Inventory location"
    assert_includes @response.body, "Conflicts"
    assert_includes @response.body, "fresh preview"
    assert_includes @response.body, "Exceptions report"
    assert_includes @response.body, "Data we store and retention"
    assert_includes @response.body, "30 days"
    assert_includes @response.body, "12 months"
    assert_includes @response.body, help_path
  end

  test "home get started links to help and lists reuse step" do
    get root_path,
      params: { shop: @shop.shopify_domain, embedded: "1", host: "dGVzdA" },
      headers: auth_headers
    assert_response :success
    assert_includes @response.body, "Reuse the saved mapping"
    assert_includes @response.body, help_path
    assert_includes @response.body, "Open Help"
  end
end
