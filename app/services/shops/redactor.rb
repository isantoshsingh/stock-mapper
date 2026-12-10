# frozen_string_literal: true

module Shops
  # PRODUCT_SPEC F10 Option B: full erase on shop/redact (idempotent).
  class Redactor
    def initialize(shop)
      @shop = shop
    end

    def call
      return if @shop.nil?

      domain = @shop.shopify_domain
      ActiveRecord::Base.transaction do
        purge_uploads!
        ProcessedWebhook.forget_shop!(domain)
        @shop.destroy!
      end
    end

    private

    def purge_uploads!
      @shop.imports.find_each do |import|
        import.source_file.purge if import.source_file.attached?
      end
    end
  end
end

