# frozen_string_literal: true

require "test_helper"

class Inventory::ReconcileJobTest < ActiveSupport::TestCase
  setup do
    @shop = shops(:one)
    @import = @shop.imports.create!(
      state: "needs_reconciliation",
      headers: [ "SKU" ],
      encoding: "UTF-8",
      delimiter: ",",
      has_header: true,
      preview_location_gid: "gid://shopify/Location/1",
      preview_built_at: Time.current
    )
  end

  test "runs reconciler for needs_reconciliation imports" do
    fake = Object.new
    fake.define_singleton_method(:call) { true }
    Inventory::Reconciler.expects(:new).with(@import).returns(fake)

    Inventory::ReconcileJob.perform_now(@import.id)
    assert_nil @import.reload.apply_lock_token
  end

  test "duplicate delivery does not start a second reconciler while lock held" do
    calls = 0
    Inventory::Reconciler.any_instance.stubs(:call).with do
      calls += 1
      sleep 0.05 if calls == 1
      true
    end.returns(Inventory::Reconciler::Result.new(success?: true, reconciled: 0, unresolved: 0, error: nil))

    t1 = Thread.new { Inventory::ReconcileJob.perform_now(@import.id) }
    sleep 0.01
    Inventory::ReconcileJob.perform_now(@import.id)
    t1.join

    assert_equal 1, calls
  ensure
    Inventory::Reconciler.any_instance.unstub(:call)
  end

  test "no-ops when shop is uninstalled" do
    @shop.mark_uninstalled!

    Inventory::Reconciler.expects(:new).never
    Inventory::ReconcileJob.perform_now(@import.id)
  end

  test "claim_reconcile_job is exclusive" do
    first = @import.claim_reconcile_job!
    second = @import.claim_reconcile_job!
    assert_not_nil first
    assert_nil second
    @import.release_reconcile_job_claim!(first)
    assert_not_nil @import.reload.claim_reconcile_job!
  end
end
