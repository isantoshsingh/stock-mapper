# frozen_string_literal: true

class Import < ApplicationRecord
  STATES = %w[
    uploaded
    awaiting_header_confirmation
    awaiting_mapping
    mapped
    failed
  ].freeze

  belongs_to :shop
  belongs_to :supplier_mapping, optional: true
  has_one_attached :source_file

  validates :state, inclusion: { in: STATES }
  validate :belongs_to_shop_mapping

  scope :for_shop, ->(shop) { where(shop_id: shop.id) }

  def touch_user_activity!
    update_column(:last_user_activity_at, Time.current)
  end

  def dialect_warning_list
    return [] if dialect_warnings.blank?

    dialect_warnings.split("\n").map(&:strip).reject(&:blank?)
  end

  def apply_blocked_without_location?
    !shop.location_configured?
  end

  private

  def belongs_to_shop_mapping
    return if supplier_mapping.blank?
    return if supplier_mapping.shop_id == shop_id

    errors.add(:supplier_mapping, "must belong to the same shop")
  end
end
