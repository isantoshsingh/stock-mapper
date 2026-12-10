# frozen_string_literal: true

require "csv"

module Imports
  class RowStager
    class Error < StandardError; end

    MAX_QTY = 1_000_000_000

    def initialize(import, normalizer:)
      @import = import
      @normalizer = normalizer
    end

    def call
      raise Error, "Source file is missing." unless @import.source_file.attached?

      @import.import_rows.delete_all

      rows = []
      parse_csv_rows.each_with_index do |record, index|
        row_number = index + 1
        original_sku, original_quantity = extract_values(record)
        normalized = @normalizer.call(original_sku)

        status, reason, proposed = classify_quantity_and_sku(original_sku, original_quantity, normalized)

        rows << {
          shop_id: @import.shop_id,
          import_id: @import.id,
          row_number: row_number,
          original_sku: original_sku.to_s,
          original_quantity: original_quantity.to_s,
          normalized_sku: normalized,
          status: status,
          reason: reason,
          proposed_quantity: proposed,
          created_at: Time.current,
          updated_at: Time.current
        }
      end

      raise Error, "CSV contained no data rows." if rows.empty?

      ImportRow.insert_all(rows)
      @import.import_rows.reload
    end

    private

    def parse_csv_rows
      records = []
      @import.source_file.open do |file|
        text = decode_file(file)
        csv = CSV.new(StringIO.new(text), col_sep: @import.delimiter.presence || ",", liberal_parsing: false)
        all = []
        while (row = csv.shift)
          all << row
        end

        data = @import.has_header ? all.drop(1) : all
        # Skip trailing/blank Excel rows so they do not inflate invalid_count.
        records = data.reject { |row| Array(row).all? { |cell| cell.to_s.strip.empty? } }
      end
      records
    rescue CSV::MalformedCSVError => e
      raise Error, "Malformed CSV: #{e.message}"
    end

    def decode_file(file)
      raw = file.read
      raw = raw.byteslice(3..) if raw.start_with?("\xEF\xBB\xBF".b)

      case @import.encoding
      when "Windows-1252"
        raw.force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8)
      else
        text = raw.force_encoding(Encoding::UTF_8)
        raise Error, "Could not decode uploaded file." unless text.valid_encoding?

        text
      end
    end

    def extract_values(record)
      headers = Array(@import.headers)
      values = Array(record).map { |cell| cell.nil? ? "" : cell.to_s }

      sku_index = column_index(@import.sku_column_index, @import.sku_column, headers)
      qty_index = column_index(@import.quantity_column_index, @import.quantity_column, headers)
      raise Error, "Mapped columns are missing from headers." if sku_index.nil? || qty_index.nil?

      [ values[sku_index].to_s, values[qty_index].to_s ]
    end

    def column_index(explicit_index, column_name, headers)
      return explicit_index if !explicit_index.nil? && explicit_index >= 0 && explicit_index < headers.length

      headers.index(column_name)
    end

    def classify_quantity_and_sku(original_sku, original_quantity, normalized)
      if original_sku.to_s.strip.empty?
        return [ "invalid", "SKU is blank.", nil ]
      end

      qty = parse_quantity(original_quantity)
      return qty if qty.is_a?(Array)

      [ "matched", nil, qty ]
    end

    def parse_quantity(raw)
      text = raw.to_s.strip
      return [ "invalid", "Quantity is blank.", nil ] if text.empty?
      return [ "invalid", "Quantity must be a whole number.", nil ] unless text.match?(/\A-?\d+\z/)

      value = Integer(text, 10)
      return [ "invalid", "Quantity must be between 0 and #{MAX_QTY}.", nil ] if value.negative? || value > MAX_QTY

      value
    end
  end
end
