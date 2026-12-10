# frozen_string_literal: true

module Imports
  class DialectOverride
    Result = Struct.new(:success?, :import, :error, keyword_init: true)

    def initialize(import, encoding:, delimiter:)
      @import = import
      @encoding = encoding.to_s
      @delimiter = normalize_delimiter(delimiter)
    end

    def call
      unless %w[awaiting_header_confirmation awaiting_mapping].include?(@import.state)
        return failure("Dialect can only be changed before mapping is saved.")
      end
      return failure("Source file is missing.") unless @import.source_file.attached?

      dialect = nil
      @import.source_file.open do |file|
        dialect = DialectDetector.new(
          io: file,
          encoding_override: @encoding,
          delimiter_override: @delimiter
        ).call
      end

      return failure(dialect.error) unless dialect.success?

      apply_dialect!(dialect)
      maybe_reuse_mapping!

      Result.new(success?: true, import: @import.reload, error: nil)
    rescue ActiveRecord::RecordInvalid => e
      failure(e.record.errors.full_messages.to_sentence)
    end

    private

    def normalize_delimiter(value)
      case value.to_s
      when "comma", "," then ","
      when "semicolon", ";" then ";"
      when "tab", "\\t", "\t" then "\t"
      when "pipe", "|" then "|"
      else
        value
      end
    end

    def apply_dialect!(dialect)
      state = if dialect.needs_header_confirmation || dialect.has_header.nil?
        "awaiting_header_confirmation"
      else
        "awaiting_mapping"
      end

      suggestion = if !dialect.has_header.nil?
        Mappings::Suggester.new(headers: dialect.headers, has_header: dialect.has_header).call
      end

      @import.update!(
        state: state,
        encoding: dialect.encoding,
        delimiter: dialect.delimiter,
        has_header: dialect.has_header,
        header_confirmation_required: dialect.needs_header_confirmation || dialect.has_header.nil?,
        dialect_warnings: dialect.warnings.join("\n"),
        headers: dialect.headers,
        sample_rows: dialect.sample_rows,
        estimated_data_rows: dialect.estimated_data_rows,
        suggested_sku_column: suggestion&.sku_column,
        suggested_quantity_column: suggestion&.quantity_column,
        suggestion_confidence: suggestion&.confidence,
        mapping_requires_confirmation: suggestion.nil? ? true : suggestion.requires_confirmation,
        mapping_fingerprint: dialect.has_header.nil? ? nil : Mappings::Fingerprint.call(
          headers: dialect.headers,
          has_header: dialect.has_header == true
        ),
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
    end

    def maybe_reuse_mapping!
      return unless @import.state == "awaiting_mapping"
      return if @import.mapping_fingerprint.blank?

      mapping = Mappings::Reuse.find_for(
        @import.shop,
        fingerprint: @import.mapping_fingerprint,
        headers: @import.headers
      )
      return unless mapping

      @import.update!(
        state: "mapped",
        supplier_mapping: mapping,
        supplier_name: mapping.name,
        sku_column: mapping.sku_column,
        quantity_column: mapping.quantity_column,
        sku_column_index: mapping.sku_column_index,
        quantity_column_index: mapping.quantity_column_index,
        encoding: mapping.encoding.presence || @import.encoding,
        delimiter: mapping.delimiter.presence || @import.delimiter,
        has_header: mapping.has_header,
        strip_leading_zeros: mapping.strip_leading_zeros,
        strip_dashes: mapping.strip_dashes,
        mapping_reused: true,
        mapping_requires_confirmation: false
      )
      Imports::PreviewEnqueuer.call(@import)
    end

    def failure(message)
      Result.new(success?: false, import: @import, error: message)
    end
  end
end
