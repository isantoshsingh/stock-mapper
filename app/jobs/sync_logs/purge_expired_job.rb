# frozen_string_literal: true

module SyncLogs
  class PurgeExpiredJob < ApplicationJob
    queue_as :default

    def perform
      SyncLogs::ExpiredPurger.new.call
    end
  end
end
