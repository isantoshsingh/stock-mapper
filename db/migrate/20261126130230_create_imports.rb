# frozen_string_literal: true

class CreateImports < ActiveRecord::Migration[8.1]
  def change
    create_table :imports do |t|
      t.references :shop, null: false, foreign_key: true
      t.references :supplier_mapping, foreign_key: true
      t.string :state, null: false, default: "uploaded"
      t.string :encoding
      t.string :delimiter
      t.boolean :has_header
      t.boolean :header_confirmation_required, null: false, default: false
      t.text :dialect_warnings
      t.jsonb :headers, null: false, default: []
      t.jsonb :sample_rows, null: false, default: []
      t.integer :estimated_data_rows, default: 0, null: false
      t.string :suggested_sku_column
      t.string :suggested_quantity_column
      t.string :suggestion_confidence
      t.boolean :mapping_requires_confirmation, null: false, default: true
      t.string :sku_column
      t.string :quantity_column
      t.string :supplier_name
      t.string :mapping_fingerprint
      t.boolean :mapping_reused, null: false, default: false
      t.string :original_filename
      t.string :content_type
      t.bigint :byte_size
      t.datetime :last_user_activity_at
      t.text :error_message

      t.timestamps
    end

    add_index :imports, [ :shop_id, :state ]
    add_index :imports, [ :shop_id, :created_at ]
  end
end
