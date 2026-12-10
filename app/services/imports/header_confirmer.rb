# frozen_string_literal: true

module Imports
  class HeaderConfirmer
    class Error < StandardError; end

    def initialize(import, has_header:)
      @import = import
      @has_header = has_header
    end

    def call
      raise Error, "Header confirmation is not pending." unless @import.state == "awaiting_header_confirmation"
      raise Error, "Source file is missing." unless @import.source_file.attached?
      raise Error, "Choose whether the file has a header row." unless [ true, false ].include?(@has_header)

      dialect = nil
      @import.source_file.open do |file|
        dialect = DialectDetector.new(
          io: file,
          encoding_override: @import.encoding,
          delimiter_override: @import.delimiter,
          has_header_override: @has_header
        ).call
      end

      raise Error, dialect.error unless dialect.success?

      fingerprint = Mappings::Fingerprint.call(headers: dialect.headers, has_header: @has_header)
      suggestion = Mappings::Suggester.new(headers: dialect.headers, has_header: @has_header).call

      enqueue_preview = false
      @import.update!(
        state: "awaiting_mapping",
        has_header: @has_header,
        header_confirmation_required: false,
        encoding: dialect.encoding,
        delimiter: dialect.delimiter,
        dialect_warnings: dialect.warnings.join("\n"),
        headers: dialect.headers,
        sample_rows: dialect.sample_rows,
        estimated_data_rows: dialect.estimated_data_rows,
        mapping_fingerprint: fingerprint,
        suggested_sku_column: suggestion.sku_column,
        suggested_quantity_column: suggestion.quantity_column,
        suggestion_confidence: suggestion.confidence,
        mapping_requires_confirmation: suggestion.requires_confirmation,
        mapping_reused: false,
        supplier_mapping: nil,
        supplier_name: nil,
        sku_column: nil,
        quantity_column: nil,
        sku_column_index: nil,
        quantity_column_index: nil,
        last_user_activity_at: Time.current,
        error_message: nil
      )

      mapping = Mappings::Reuse.find_for(
        @import.shop,
        fingerprint: fingerprint,
        headers: dialect.headers
      )
      if mapping
        @import.update!(
          state: "mapped",
          supplier_mapping: mapping,
          supplier_name: mapping.name,
          sku_column: mapping.sku_column,
          quantity_column: mapping.quantity_column,
          sku_column_index: mapping.sku_column_index,
          quantity_column_index: mapping.quantity_column_index,
          strip_leading_zeros: mapping.strip_leading_zeros,
          strip_dashes: mapping.strip_dashes,
          mapping_reused: true,
          mapping_requires_confirmation: false
        )
        enqueue_preview = true
      end

      Imports::PreviewEnqueuer.call(@import) if enqueue_preview

      @import
    end
  end
end
