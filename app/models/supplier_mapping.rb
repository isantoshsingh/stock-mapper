# frozen_string_literal: true

class SupplierMapping < ApplicationRecord
  belongs_to :shop
  has_many :imports, dependent: :nullify

  validates :name, :fingerprint, :sku_column, :quantity_column, presence: true
  validates :name, uniqueness: { scope: :shop_id }
  validate :columns_must_differ

  private

  def columns_must_differ
    if sku_column_index.present? && quantity_column_index.present?
      if sku_column_index == quantity_column_index
        errors.add(:quantity_column, "must be different from SKU column")
      end
      return
    end

    return if sku_column.blank? || quantity_column.blank?
    return if sku_column != quantity_column

    errors.add(:quantity_column, "must be different from SKU column")
  end
end
