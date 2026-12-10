# frozen_string_literal: true

module Imports
  class Creator
    Result = Struct.new(:success?, :import, :error, keyword_init: true)

    ALLOWED_EXTENSIONS = %w[.csv .txt].freeze
    ALLOWED_CONTENT_TYPES = [
      "text/csv",
      "text/plain",
      "application/csv",
      "application/vnd.ms-excel",
      "application/octet-stream"
    ].freeze

    def initialize(shop, uploaded_file:)
      @shop = shop
      @uploaded_file = uploaded_file
    end

    def call
      validation_error = validate_upload
      return Result.new(success?: false, import: nil, error: validation_error) if validation_error

      @uploaded_file.tempfile.rewind
      dialect = DialectDetector.new(io: @uploaded_file.tempfile).call
      unless dialect.success?
        return Result.new(success?: false, import: nil, error: dialect.error)
      end

      import = nil
      enqueue_preview = false
      ActiveRecord::Base.transaction do
        import = @shop.imports.create!(
          state: "uploaded",
          original_filename: safe_filename,
          content_type: @uploaded_file.content_type,
          byte_size: @uploaded_file.size,
          last_user_activity_at: Time.current
        )

        @uploaded_file.tempfile.rewind
        import.source_file.attach(
          io: @uploaded_file.tempfile,
          filename: safe_filename,
          content_type: @uploaded_file.content_type.presence || "text/csv"
        )

        apply_dialect!(import, dialect)
        enqueue_preview = maybe_reuse_mapping!(import)
      end

      # Enqueue after commit so Solid Queue / async workers never see a missing import.
      Imports::PreviewEnqueuer.call(import) if enqueue_preview

      Result.new(success?: true, import: import.reload, error: nil)
    rescue ActiveRecord::RecordInvalid => e
      Result.new(success?: false, import: import, error: e.record.errors.full_messages.to_sentence)
    end

    private

    def validate_upload
      return "Please choose a CSV or TXT file." if @uploaded_file.blank?

      extension = File.extname(safe_filename).downcase
      return "Only .csv and .txt files are supported." unless ALLOWED_EXTENSIONS.include?(extension)

      if @uploaded_file.content_type.present? && !ALLOWED_CONTENT_TYPES.include?(@uploaded_file.content_type)
        return "Unsupported file type."
      end

      max_bytes = Rails.configuration.x.stock_mapper.max_upload_bytes
      return "File exceeds the maximum size of #{max_bytes} bytes." if @uploaded_file.size > max_bytes

      nil
    end

    def safe_filename
      name = @uploaded_file.original_filename.to_s
      File.basename(name).gsub(/[^\w.\-]+/, "_")
    end

    def apply_dialect!(import, dialect)
      state = if dialect.needs_header_confirmation || dialect.has_header.nil?
        "awaiting_header_confirmation"
      else
        "awaiting_mapping"
      end

      suggestion = if !dialect.has_header.nil?
        Mappings::Suggester.new(headers: dialect.headers, has_header: dialect.has_header).call
      end

      import.update!(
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
        error_message: nil
      )
    end

    # Returns true when a preview job should be enqueued after the surrounding transaction commits.
    def maybe_reuse_mapping!(import)
      return false unless import.state == "awaiting_mapping"
      return false if import.mapping_fingerprint.blank?

      mapping = Mappings::Reuse.find_for(
        @shop,
        fingerprint: import.mapping_fingerprint,
        headers: import.headers
      )
      return false unless mapping

      import.update!(
        state: "mapped",
        supplier_mapping: mapping,
        supplier_name: mapping.name,
        sku_column: mapping.sku_column,
        quantity_column: mapping.quantity_column,
        sku_column_index: mapping.sku_column_index,
        quantity_column_index: mapping.quantity_column_index,
        encoding: mapping.encoding.presence || import.encoding,
        delimiter: mapping.delimiter.presence || import.delimiter,
        has_header: mapping.has_header,
        strip_leading_zeros: mapping.strip_leading_zeros,
        strip_dashes: mapping.strip_dashes,
        mapping_reused: true,
        mapping_requires_confirmation: false
      )
      true
    end
  end
end
