# frozen_string_literal: true

require "digest"

module Skus
  class Normalizer
    def initialize(strip_leading_zeros: false, strip_dashes: false)
      @strip_leading_zeros = strip_leading_zeros
      @strip_dashes = strip_dashes
    end

    def call(value)
      text = value.to_s
      text = text.strip
      text = text.gsub(/\s+/, " ")
      text = text.downcase
      text = text.delete("-") if @strip_dashes
      text = text.sub(/\A0+(?=\d)/, "") if @strip_leading_zeros
      text
    end

    def fingerprint
      Digest::SHA256.hexdigest(
        [
          "trim",
          "collapse_ws",
          "casefold",
          @strip_leading_zeros ? "strip_zeros" : "keep_zeros",
          @strip_dashes ? "strip_dashes" : "keep_dashes"
        ].join("|")
      )
    end

    def self.for_rules(strip_leading_zeros:, strip_dashes:)
      new(strip_leading_zeros: strip_leading_zeros, strip_dashes: strip_dashes)
    end
  end
end
