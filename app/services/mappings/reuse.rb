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
        .detect { |mapping| compatible?(mapping, header_list) }
    end

    def self.compatible?(mapping, header_list)
      if mapping.sku_column_index.present? && mapping.quantity_column_index.present?
        sku_i = mapping.sku_column_index
        qty_i = mapping.quantity_column_index
        return false unless sku_i.between?(0, header_list.length - 1)
        return false unless qty_i.between?(0, header_list.length - 1)
        return false if sku_i == qty_i

        labels_compatible?(header_list[sku_i], mapping.sku_column) &&
          labels_compatible?(header_list[qty_i], mapping.quantity_column)
      else
        # Legacy templates without indices: name presence only (first-match staging).
        header_list.include?(mapping.sku_column) && header_list.include?(mapping.quantity_column)
      end
    end
    private_class_method :compatible?

    # Match Fingerprint normalization so case/spacing/punctuation-only drift still reuses.
    def self.labels_compatible?(left, right)
      AliasDictionary.normalize_header(left) == AliasDictionary.normalize_header(right)
    end
    private_class_method :labels_compatible?
  end
end
