# frozen_string_literal: true

module Mappings
  class Suggester
    Result = Struct.new(
      :sku_column,
      :quantity_column,
      :confidence,
      :requires_confirmation,
      keyword_init: true
    )

    def initialize(headers:, has_header:)
      @headers = Array(headers)
      @has_header = has_header
      @dictionary = AliasDictionary.new
    end

    def call
      return uncertain_result if @headers.empty? || @headers.size < 2
      return positional_uncertain unless @has_header

      sku_hits = @headers.select { |header| @dictionary.sku_match?(header) }
      qty_hits = @headers.select { |header| @dictionary.quantity_match?(header) }

      sku = sku_hits.first
      qty = qty_hits.first

      if sku.present? && qty.present? && sku != qty && sku_hits.size == 1 && qty_hits.size == 1
        Result.new(
          sku_column: sku,
          quantity_column: qty,
          confidence: "high",
          requires_confirmation: false
        )
      elsif sku.present? && qty.present? && sku != qty
        Result.new(
          sku_column: sku,
          quantity_column: qty,
          confidence: "medium",
          requires_confirmation: true
        )
      else
        uncertain_result
      end
    end

    private

    def positional_uncertain
      Result.new(
        sku_column: @headers[0],
        quantity_column: @headers[1],
        confidence: "low",
        requires_confirmation: true
      )
    end

    def uncertain_result
      Result.new(
        sku_column: nil,
        quantity_column: nil,
        confidence: "low",
        requires_confirmation: true
      )
    end
  end
end
