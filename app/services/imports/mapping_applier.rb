# frozen_string_literal: true

module Imports
  class MappingApplier
    Result = Struct.new(:success?, :error, keyword_init: true)

    def initialize(
      import,
      supplier_name:,
      sku_column: nil,
      quantity_column: nil,
      sku_column_index: nil,
      quantity_column_index: nil,
      strip_leading_zeros: false,
      strip_dashes: false
    )
      @import = import
      @supplier_name = supplier_name.to_s.strip
      @headers = Array(import.headers)
      @sku_index = resolve_index(sku_column_index, sku_column)
      @qty_index = resolve_index(quantity_column_index, quantity_column)
      @sku_column = @sku_index ? @headers[@sku_index].to_s : ""
      @quantity_column = @qty_index ? @headers[@qty_index].to_s : ""
      @strip_leading_zeros = strip_leading_zeros == true
      @strip_dashes = strip_dashes == true
    end

    def call
      return failure("Import is not ready for mapping.") unless %w[awaiting_mapping mapped preview_ready matching_failed needs_reconciliation].include?(@import.state)
      return failure("Supplier / template name is required.") if @supplier_name.blank?
      return failure("Choose both SKU and Quantity columns.") if @sku_index.nil? || @qty_index.nil?
      return failure("SKU and Quantity must be different columns.") if @sku_index == @qty_index

      fingerprint = Mappings::Fingerprint.call(
        headers: @headers,
        has_header: @import.has_header == true
      )

      mapping = @import.shop.supplier_mappings.find_or_initialize_by(name: @supplier_name)
      mapping.assign_attributes(
        fingerprint: fingerprint,
        sku_column: @sku_column,
        quantity_column: @quantity_column,
        sku_column_index: @sku_index,
        quantity_column_index: @qty_index,
        has_header: @import.has_header == true,
        encoding: @import.encoding,
        delimiter: @import.delimiter,
        strip_leading_zeros: @strip_leading_zeros,
        strip_dashes: @strip_dashes,
        dialect_overrides: {
          "encoding" => @import.encoding,
          "delimiter" => @import.delimiter
        }
      )
      mapping.save!

      @import.update!(
        state: "mapped",
        supplier_mapping: mapping,
        supplier_name: @supplier_name,
        sku_column: @sku_column,
        quantity_column: @quantity_column,
        sku_column_index: @sku_index,
        quantity_column_index: @qty_index,
        strip_leading_zeros: @strip_leading_zeros,
        strip_dashes: @strip_dashes,
        mapping_fingerprint: fingerprint,
        mapping_reused: false,
        mapping_requires_confirmation: false,
        last_user_activity_at: Time.current,
        error_message: nil
      )

      Imports::PreviewEnqueuer.call(@import)
      Result.new(success?: true, error: nil)
    rescue ActiveRecord::RecordInvalid => e
      failure(e.record.errors.full_messages.to_sentence)
    end

    private

    def resolve_index(explicit_index, column_name)
      if !explicit_index.nil? && explicit_index.to_s != ""
        index = explicit_index.is_a?(Integer) ? explicit_index : Integer(explicit_index.to_s, 10)
        return index if index >= 0 && index < @headers.length

        return nil
      end

      Mappings::ColumnOptions.first_index_for(@headers, column_name)
    rescue ArgumentError, TypeError
      nil
    end

    def failure(message)
      Result.new(success?: false, error: message)
    end
  end
end
