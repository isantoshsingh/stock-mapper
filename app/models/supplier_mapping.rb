# frozen_string_literal: true

class SupplierMapping < ApplicationRecord
  belongs_to :shop
  has_many :imports, dependent: :nullify

  validates :name, :fingerprint, :sku_column, :quantity_column, presence: true
  validates :name, uniqueness: { scope: :shop_id }
  validate :columns_must_differ

  private

  def columns_must_differ
    return if sku_column.blank? || quantity_column.blank?
    return if sku_column != quantity_column

    errors.add(:quantity_column, "must be different from SKU column")
  end
end
