# frozen_string_literal: true

module Inventory
  class ReconcileJob < ApplicationJob
    queue_as :default

    def perform(import_id)
      import = Import.find_by(id: import_id)
      return if import.nil?
      return if import.shop.uninstalled?
      return unless import.needs_reconciliation?

      token = import.claim_reconcile_job!
      return if token.blank?

      begin
        import.reload
        return unless import.apply_lock_token == token
        return unless import.needs_reconciliation?

        Inventory::Reconciler.new(import).call
      ensure
        import.release_reconcile_job_claim!(token)
      end
    end
  end
end
