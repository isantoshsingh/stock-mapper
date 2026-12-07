# frozen_string_literal: true

class CreateSupplierMappings < ActiveRecord::Migration[8.1]
  def change
    create_table :supplier_mappings do |t|
      t.references :shop, null: false, foreign_key: true
      t.string :name, null: false
      t.string :fingerprint, null: false
      t.string :sku_column, null: false
      t.string :quantity_column, null: false
      t.boolean :has_header, null: false, default: true
      t.string :encoding
      t.string :delimiter
      t.boolean :strip_leading_zeros, null: false, default: false
      t.boolean :strip_dashes, null: false, default: false
      t.jsonb :dialect_overrides, null: false, default: {}

      t.timestamps
    end

    add_index :supplier_mappings, [ :shop_id, :name ], unique: true
    add_index :supplier_mappings, [ :shop_id, :fingerprint ]
  end
end
