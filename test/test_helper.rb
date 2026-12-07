ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "mocha/minitest"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    include ActiveJob::TestHelper

    setup do
      ActiveJob::Base.queue_adapter = :test
      ENV["STOCK_MAPPER_APPLY_NO_SLEEP"] = "1"
    end

    def uploaded_file(contents, name, content_type: "text/csv")
      tempfile = Tempfile.new([ File.basename(name, ".*"), File.extname(name) ])
      tempfile.binmode
      tempfile.write(contents)
      tempfile.rewind
      ActionDispatch::Http::UploadedFile.new(
        tempfile: tempfile,
        filename: name,
        type: content_type
      )
    end
  end
end

module AuthenticationTestHelper
  def authenticate_as(shop)
    session = ShopifyAPI::Auth::Session.new(
      id: "offline_#{shop.shopify_domain}",
      shop: shop.shopify_domain,
      access_token: shop.shopify_token
    )

    AuthenticatedController.any_instance.stubs(:activate_shopify_session).yields
    AuthenticatedController.any_instance.stubs(:current_shopify_domain).returns(shop.shopify_domain)
    AuthenticatedController.any_instance.stubs(:current_shopify_session).returns(session)
    AuthenticatedController.any_instance.stubs(:shopify_id_token).returns("test-id-token")
    AuthenticatedController.any_instance.stubs(:jwt_payload).returns(
      Struct.new(:shopify_domain).new(shop.shopify_domain)
    )
    AuthenticatedController.any_instance.stubs(:jwt_shopify_domain).returns(shop.shopify_domain)
  end

  def auth_headers
    { "Authorization" => "Bearer test-id-token" }
  end
end

class ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
end
