# frozen_string_literal: true

module Imports
  class PurgeExpiredCsvJob < ApplicationJob
    queue_as :default

    def perform
      Imports::ExpiredCsvPurger.new.call
    end
  end
end
