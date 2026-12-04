# frozen_string_literal: true

module Imports
  class BuildPreviewJob < ApplicationJob
    queue_as :default

    def perform(import_id)
      import = Import.find(import_id)
      return if import.shop.uninstalled?

      Imports::PreviewBuilder.new(import).call
    end
  end
end
