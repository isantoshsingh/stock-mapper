# frozen_string_literal: true

require "csv"

module Imports
  class SyncLogReport
    ROW_HEADERS = [
      "row_number",
      "original_sku",
      "original_quantity",
      "status",
      "reason",
      "variant_gid"
    ].freeze

    def initialize(sync_log)
      @sync_log = sync_log
    end

    def call
      CSV.generate do |csv|
        write_summary(csv)
        csv << []
        csv << ROW_HEADERS
        @sync_log.sync_log_rows.order(:row_number).find_each do |row|
          csv << [
            row.row_number,
            escape(row.original_sku),
            escape(row.original_quantity),
            escape(row.status),
            escape(row.reason),
            escape(row.variant_gid)
          ]
        end
      end
    end

    private

    def write_summary(csv)
      csv << [ "field", "value" ]
      [
        [ "shop", @sync_log.shop.shopify_domain ],
        [ "supplier_name", @sync_log.supplier_name ],
        [ "started_at", @sync_log.started_at&.iso8601 ],
        [ "finished_at", @sync_log.finished_at&.iso8601 ],
        [ "acting_user", @sync_log.acting_user ],
        [ "api_version", @sync_log.api_version ],
        [ "location_gid", @sync_log.location_gid ],
        [ "location_name", @sync_log.location_name ],
        [ "normalization_rules", @sync_log.normalization_rules.to_json ],
        [ "counts", @sync_log.counts.to_json ]
      ].each do |field, value|
        csv << [ field, escape(value) ]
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
