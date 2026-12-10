# frozen_string_literal: true

require "test_helper"

class ShopRedactJobTest < ActiveSupport::TestCase
  test "redacts shop data and is idempotent on duplicate delivery" do
    shop = shops(:one)
    import = shop.imports.create!(
      state: "applied",
      headers: [ "SKU", "Quantity" ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      original_filename: "a.csv"
    )
    import.source_file.attach(
      io: StringIO.new("SKU,Quantity\nA,1\n"),
      filename: "a.csv",
      content_type: "text/csv"
    )
    domain = shop.shopify_domain
    ProcessedWebhook.create!(
      webhook_id: "wh-redact-domain",
      topic: "shop/redact",
      shop_domain: domain,
      created_at: Time.current
    )

    assert_difference("Shop.count", -1) do
      ShopRedactJob.perform_now(topic: "shop/redact", shop_domain: domain, webhook: {})
    end
    assert_nil Shop.find_by(shopify_domain: domain)
    assert_equal 0, ProcessedWebhook.where(shop_domain: domain).count

    assert_nothing_raised do
      ShopRedactJob.perform_now(topic: "shop/redact", shop_domain: domain, webhook: {})
    end
  end
end

