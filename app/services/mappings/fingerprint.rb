# frozen_string_literal: true

require "digest"

module Mappings
  class Fingerprint
    def self.call(headers:, has_header:)
      normalized = Array(headers).each_with_index.map do |header, index|
        label = has_header ? AliasDictionary.normalize_header(header) : "column_#{index}"
        "#{index}:#{label}"
      end

      payload = [ has_header ? "h1" : "h0", *normalized ].join("|")
      Digest::SHA256.hexdigest(payload)
    end
  end
end
