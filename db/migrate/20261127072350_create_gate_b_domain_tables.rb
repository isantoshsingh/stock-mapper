# frozen_string_literal: true

class CreateGateBDomainTables < ActiveRecord::Migration[8.1]
  def change
    create_table :sku_index_refreshes do |t|
      t.references :shop, null: false, foreign_key: true
      t.string :normalization_fingerprint, null: false
      t.string :status, null: false, default: "pending"
      t.integer :variant_count, null: false, default: 0
      t.datetime :refreshed_at
      t.string :bulk_operation_id
      t.text :error_message

      t.timestamps
    end
    add_index :sku_index_refreshes, [ :shop_id, :normalization_fingerprint, :status ]

    create_table :shop_variant_skus do |t|
      t.references :shop, null: false, foreign_key: true
      t.references :sku_index_refresh, null: false, foreign_key: true
      t.string :variant_gid, null: false
      t.string :inventory_item_gid, null: false
      t.string :raw_sku, null: false, default: ""
      t.string :normalized_key, null: false, default: ""
      t.string :normalization_fingerprint, null: false
      t.string :variant_title
      t.string :product_title

      t.timestamps
    end
    add_index :shop_variant_skus, [ :shop_id, :variant_gid ], unique: true
    add_index :shop_variant_skus, [ :shop_id, :normalized_key ]
    add_index :shop_variant_skus, [ :shop_id, :normalization_fingerprint ]

    create_table :import_rows do |t|
      t.references :shop, null: false, foreign_key: true
      t.references :import, null: false, foreign_key: true
      t.integer :row_number, null: false
      t.string :original_sku, null: false, default: ""
      t.string :original_quantity, null: false, default: ""
      t.string :normalized_sku, null: false, default: ""
      t.string :status, null: false
      t.string :reason
      t.string :variant_gid
      t.string :inventory_item_gid
      t.string :variant_title
      t.string :product_title
      t.bigint :preview_available_quantity
      t.bigint :proposed_quantity
      t.string :apply_outcome
      t.string :apply_reason
      t.bigint :sync_batch_id

      t.timestamps
    end
    add_index :import_rows, [ :import_id, :row_number ], unique: true
    add_index :import_rows, [ :import_id, :status ]
    add_index :import_rows, [ :import_id, :normalized_sku ]

    create_table :sync_logs do |t|
      t.references :shop, null: false, foreign_key: true
      t.references :import, null: false, foreign_key: true
      t.string :supplier_name
      t.string :api_version, null: false
      t.string :location_gid, null: false
      t.string :location_name
      t.jsonb :normalization_rules, null: false, default: {}
      t.jsonb :counts, null: false, default: {}
      t.string :acting_user
      t.datetime :started_at, null: false
      t.datetime :finished_at

      t.timestamps
    end
    add_index :sync_logs, [ :shop_id, :created_at ]

    create_table :sync_batches do |t|
      t.references :shop, null: false, foreign_key: true
      t.references :import, null: false, foreign_key: true
      t.references :sync_log, null: false, foreign_key: true
      t.references :import_row, null: false, foreign_key: true
      t.integer :batch_sequence, null: false
      t.string :idempotency_key, null: false
      t.string :reference_document_uri, null: false
      t.string :api_version, null: false
      t.jsonb :payload, null: false, default: {}
      t.string :state, null: false, default: "pending"
      t.integer :attempts, null: false, default: 0
      t.datetime :first_sent_at
      t.datetime :last_attempt_at
      t.jsonb :response_metadata, null: false, default: {}
      t.text :error_message

      t.timestamps
    end
    add_index :sync_batches, :idempotency_key, unique: true
    add_index :sync_batches, [ :import_id, :batch_sequence ], unique: true
    add_index :sync_batches, [ :shop_id, :state ]

    create_table :sync_log_rows do |t|
      t.references :sync_log, null: false, foreign_key: true
      t.references :import_row, foreign_key: true
      t.integer :row_number, null: false
      t.string :original_sku, null: false, default: ""
      t.string :original_quantity, null: false, default: ""
      t.string :status, null: false
      t.string :reason
      t.string :variant_gid

      t.timestamps
    end
    add_index :sync_log_rows, [ :sync_log_id, :row_number ]

    change_table :imports, bulk: true do |t|
      t.bigint :sku_index_refresh_id
      t.string :normalization_fingerprint
      t.boolean :strip_leading_zeros, null: false, default: false
      t.boolean :strip_dashes, null: false, default: false
      t.datetime :preview_built_at
      t.string :preview_location_gid
      t.string :preview_location_name
      t.integer :matched_count, null: false, default: 0
      t.integer :unmatched_count, null: false, default: 0
      t.integer :ambiguous_count, null: false, default: 0
      t.integer :invalid_count, null: false, default: 0
      t.integer :eligible_count, null: false, default: 0
      t.integer :distinct_sku_count, null: false, default: 0
      t.datetime :apply_confirmed_at
      t.bigint :active_sync_log_id
    end

    add_foreign_key :imports, :sku_index_refreshes, column: :sku_index_refresh_id
    add_index :imports, :sku_index_refresh_id
  end
end
