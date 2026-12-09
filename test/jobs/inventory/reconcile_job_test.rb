# frozen_string_literal: true

require "test_helper"

class Inventory::ReconcileJobTest < ActiveSupport::TestCase
  test "runs reconciler for needs_reconciliation imports" do
    shop = shops(:one)
    import = shop.imports.create!(
      state: "needs_reconciliation",
      headers: [ "SKU" ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      preview_location_gid: "gid://shopify/Location/1",
      preview_built_at: Time.current
    )

    fake = Object.new
    fake.define_singleton_method(:call) { true }
    Inventory::Reconciler.expects(:new).with(import).returns(fake)

    Inventory::ReconcileJob.perform_now(import.id)
  end

  test "no-ops when shop is uninstalled" do
    shop = shops(:one)
    import = shop.imports.create!(
      state: "needs_reconciliation",
      headers: [ "SKU" ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      preview_location_gid: "gid://shopify/Location/1",
      preview_built_at: Time.current
    )
    shop.mark_uninstalled!

    Inventory::Reconciler.expects(:new).never
    Inventory::ReconcileJob.perform_now(import.id)
  end
end
