# frozen_string_literal: true

module Inventory
  class ApplyJob < ApplicationJob
    queue_as :default

    def perform(import_id, acting_user: nil)
      import = Import.find_by(id: import_id)
      return if import.nil?
      return if import.shop.uninstalled?
      return unless import.state == "applying"

      token = import.claim_apply_job!
      return if token.blank?

      begin
        import.reload
        return unless import.apply_lock_token == token
        return unless import.state == "applying"

        Inventory::ApplyRunner.new(import, acting_user: acting_user).call
      ensure
        import.release_apply_job_claim!(token)
      end
    end
  end
end
