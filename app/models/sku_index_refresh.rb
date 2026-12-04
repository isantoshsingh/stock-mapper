# frozen_string_literal: true

class SkuIndexRefresh < ApplicationRecord
  STATUSES = %w[pending complete failed].freeze

  belongs_to :shop
  has_many :shop_variant_skus, dependent: :delete_all

  validates :normalization_fingerprint, :status, presence: true
  validates :status, inclusion: { in: STATUSES }

  scope :complete, -> { where(status: "complete") }

  def complete?
    status == "complete"
  end
end
