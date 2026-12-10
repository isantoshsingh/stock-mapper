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

      rows = @import.import_rows.to_a
      mark_csv_duplicate_collisions!(rows)

      # Include blank normalized_sku rows so they become unmatched (index excludes "").
      matchable = rows.reject { |row| row.status == "invalid" || row.status == "ambiguous" }
      keys = matchable.map(&:normalized_sku).reject(&:blank?).uniq
      index_groups = load_index_groups_for(keys)

      unmatched_ids = []
      shop_ambiguous_ids = []
      unique_by_id = {}

      matchable.each do |row|
        matches = index_groups[row.normalized_sku] || []
        case matches.size
        when 0
          unmatched_ids << row.id
        when 1
          unique_by_id[row.id] = matches.first
        else
          shop_ambiguous_ids << row.id
        end
      end

      clear_match!(unmatched_ids, status: "unmatched", reason: "No Shopify variant matches this SKU.")
      clear_match!(shop_ambiguous_ids, status: "ambiguous", reason: "Multiple Shopify variants share this normalized SKU.")
      apply_unique_matches!(unique_by_id)

      @import.import_rows.reload
    end

    private

    # Only load index rows whose normalized keys appear in this CSV (M9 / §5.4.1).
    def load_index_groups_for(keys)
      return {} if keys.empty?

      @import.shop.shop_variant_skus
        .where(sku_index_refresh_id: @refresh.id, normalized_key: keys)
        .where.not(normalized_key: "")
        .select(
          :id,
          :normalized_key,
          :variant_gid,
          :inventory_item_gid,
          :variant_title,
          :product_title
        )
        .group_by(&:normalized_key)
    end

    def mark_csv_duplicate_collisions!(rows)
      candidates = rows.reject { |row| row.status == "invalid" || row.normalized_sku.blank? }
      collision_ids = candidates
        .group_by(&:normalized_sku)
        .each_value
        .select { |group| group.size >= 2 }
        .flat_map { |group| group.map(&:id) }

      return if collision_ids.empty?

      now = Time.current
      ImportRow.where(id: collision_ids).update_all(
        status: "ambiguous",
        reason: "Duplicate normalized SKU in this CSV.",
        variant_gid: nil,
        inventory_item_gid: nil,
        variant_title: nil,
        product_title: nil,
        preview_available_quantity: nil,
        updated_at: now
      )

      collision_id_set = collision_ids.to_set
      rows.each do |row|
        next unless collision_id_set.include?(row.id)

        row.status = "ambiguous"
        row.reason = "Duplicate normalized SKU in this CSV."
        row.variant_gid = nil
        row.inventory_item_gid = nil
        row.variant_title = nil
        row.product_title = nil
        row.preview_available_quantity = nil
      end
    end

    def clear_match!(ids, status:, reason:)
      return if ids.empty?

      ImportRow.where(id: ids).update_all(
        status: status,
        reason: reason,
        variant_gid: nil,
        inventory_item_gid: nil,
        variant_title: nil,
        product_title: nil,
        updated_at: Time.current
      )
    end

    def apply_unique_matches!(unique_by_id)
      unique_by_id.each do |row_id, match|
        ImportRow.where(id: row_id).update_all(
          status: "matched",
          reason: nil,
          variant_gid: match.variant_gid,
          inventory_item_gid: match.inventory_item_gid,
          variant_title: match.variant_title,
          product_title: match.product_title,
          updated_at: Time.current
        )
      end
    end
  end
end
