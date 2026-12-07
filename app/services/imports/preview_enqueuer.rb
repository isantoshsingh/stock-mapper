# frozen_string_literal: true

module Imports
  class PreviewEnqueuer
    def self.call(import)
      Imports::BuildPreviewJob.perform_later(import.id)
    end
  end
end
