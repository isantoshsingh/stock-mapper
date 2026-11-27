# frozen_string_literal: true

module Mappings
  class AliasDictionary
    SKU_ALIASES = [
      "sku",
      "skus",
      "product sku",
      "variant sku",
      "item sku",
      "article",
      "article no",
      "article number",
      "supplier article no",
      "supplier sku",
      "item code",
      "item no",
      "item number",
      "product code",
      "style",
      "part number",
      "part no"
    ].freeze

    QUANTITY_ALIASES = [
      "quantity",
      "qty",
      "qty available",
      "available",
      "available qty",
      "available quantity",
      "stock",
      "stock qty",
      "on hand",
      "onhand",
      "inventory",
      "inventory qty",
      "units",
      "count"
    ].freeze

    def self.normalize_header(value)
      value.to_s
        .downcase
        .gsub(/[_]+/, " ")
        .gsub(/[^a-z0-9\s]/, " ")
        .gsub(/\s+/, " ")
        .strip
    end

    def sku_match?(header)
      SKU_ALIASES.include?(self.class.normalize_header(header))
    end

    def quantity_match?(header)
      QUANTITY_ALIASES.include?(self.class.normalize_header(header))
    end
  end
end
