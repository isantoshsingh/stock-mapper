# frozen_string_literal: true

require "csv"

module Imports
  class ExceptionsReport
    HEADERS = [
      "row_number",
      "original_sku",
      "original_quantity",
      "status",
      "reason"
    ].freeze

    def initialize(import)
      @import = import
    end

    def call
      CSV.generate(headers: true) do |csv|
        csv << HEADERS
        rows_for_report.each do |row|
          csv << [
            row.row_number,
            escape(row.original_sku),
            escape(row.original_quantity),
            escape(row.apply_outcome.presence || row.status),
            escape(row.apply_reason.presence || row.reason.to_s)
          ]
        end
      end
    end

    private

    def rows_for_report
      @import.import_rows.order(:row_number).select do |row|
        %w[unmatched ambiguous invalid].include?(row.status) ||
          %w[conflict failed skipped likely_applied needs_reconciliation].include?(row.apply_outcome)
      end
    end

    # Formula-injection protection for downloadable CSV cells (OWASP CSV Injection).
    def escape(value)
      text = value.to_s
      return "'#{text}" if text.start_with?("=", "+", "-", "@", "\t", "\r")

      text
    end
  end
end
