# frozen_string_literal: true

module Imports
  class MappingApplier
    Result = Struct.new(:success?, :error, keyword_init: true)

    def initialize(import, supplier_name:, sku_column:, quantity_column:, strip_leading_zeros: false, strip_dashes: false)
      @import = import
      @supplier_name = supplier_name.to_s.strip
      @sku_column = sku_column.to_s
      @quantity_column = quantity_column.to_s
      @strip_leading_zeros = strip_leading_zeros == true
      @strip_dashes = strip_dashes == true
    end

    def call
      return failure("Import is not ready for mapping.") unless %w[awaiting_mapping mapped preview_ready matching_failed needs_reconciliation].include?(@import.state)
      return failure("Supplier / template name is required.") if @supplier_name.blank?
      return failure("Choose both SKU and Quantity columns.") if @sku_column.blank? || @quantity_column.blank?
      return failure("SKU and Quantity must be different columns.") if @sku_column == @quantity_column
      return failure("Selected columns are not present in this file.") unless columns_present?

      fingerprint = Mappings::Fingerprint.call(
        headers: @import.headers,
        has_header: @import.has_header == true
      )

      mapping = @import.shop.supplier_mappings.find_or_initialize_by(name: @supplier_name)
      mapping.assign_attributes(
        fingerprint: fingerprint,
        sku_column: @sku_column,
        quantity_column: @quantity_column,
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

    def columns_present?
      headers = Array(@import.headers)
      headers.include?(@sku_column) && headers.include?(@quantity_column)
    end

    def failure(message)
      Result.new(success?: false, error: message)
    end
  end
end
