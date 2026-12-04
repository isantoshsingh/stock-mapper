# frozen_string_literal: true

module Imports
  class Matcher
    class Error < StandardError; end

    def initialize(import, refresh:)
      @import = import
      @refresh = refresh
    end

    def call
      raise Error, "SKU index is incomplete." unless @refresh&.complete?
      raise Error, "SKU index fingerprint mismatch." unless @refresh.normalization_fingerprint == @import.normalization_fingerprint

      index_groups = @import.shop.shop_variant_skus
        .where(sku_index_refresh_id: @refresh.id)
        .where.not(normalized_key: "")
        .group_by(&:normalized_key)

      rows = @import.import_rows.to_a
      mark_csv_duplicate_collisions!(rows)

      rows.each do |row|
        next if row.status == "invalid" || row.status == "ambiguous"

        matches = index_groups[row.normalized_sku] || []
        case matches.size
        when 0
          row.update!(
            status: "unmatched",
            reason: "No Shopify variant matches this SKU.",
            variant_gid: nil,
            inventory_item_gid: nil,
            variant_title: nil,
            product_title: nil
          )
        when 1
          match = matches.first
          row.update!(
            status: "matched",
            reason: nil,
            variant_gid: match.variant_gid,
            inventory_item_gid: match.inventory_item_gid,
            variant_title: match.variant_title,
            product_title: match.product_title
          )
        else
          row.update!(
            status: "ambiguous",
            reason: "Multiple Shopify variants share this normalized SKU.",
            variant_gid: nil,
            inventory_item_gid: nil,
            variant_title: nil,
            product_title: nil
          )
        end
      end

      @import.import_rows.reload
    end

    private

    def mark_csv_duplicate_collisions!(rows)
      candidates = rows.reject { |row| row.status == "invalid" || row.normalized_sku.blank? }
      grouped = candidates.group_by(&:normalized_sku)

      grouped.each_value do |group|
        next if group.size < 2

        group.each do |row|
          row.update!(
            status: "ambiguous",
            reason: "Duplicate normalized SKU in this CSV.",
            variant_gid: nil,
            inventory_item_gid: nil,
            variant_title: nil,
            product_title: nil,
            preview_available_quantity: nil
          )
        end
      end
    end
  end
end
