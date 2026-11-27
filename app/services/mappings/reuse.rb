# frozen_string_literal: true

module Mappings
  class Reuse
    # Deterministic selection when multiple templates share a fingerprint:
    # most recently updated, then lowest id.
    def self.find_for(shop, fingerprint:, headers:)
      return nil if fingerprint.blank?

      header_list = Array(headers)
      shop.supplier_mappings
        .where(fingerprint: fingerprint)
        .order(updated_at: :desc, id: :asc)
        .detect do |mapping|
          header_list.include?(mapping.sku_column) && header_list.include?(mapping.quantity_column)
        end
    end
  end
end
