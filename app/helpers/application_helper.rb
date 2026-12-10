# frozen_string_literal: true

module ApplicationHelper
  # Show the trailing numeric id from a Shopify GID (e.g. ProductVariant/12345 → 12345).
  def abbreviated_gid(gid)
    return if gid.blank?

    gid.to_s[/\d+\z/] || gid.to_s
  end
end
