# frozen_string_literal: true

class CreateShopSettings < ActiveRecord::Migration[8.1]
  def change
    create_table :shop_settings do |t|
      t.references :shop, null: false, foreign_key: true, index: { unique: true }
      t.string :location_gid
      t.string :location_name
      t.datetime :location_verified_at

      t.timestamps
    end
  end
end
