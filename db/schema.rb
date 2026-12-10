# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_10_120500) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "import_rows", force: :cascade do |t|
    t.bigint "shop_id", null: false
    t.bigint "import_id", null: false
    t.integer "row_number", null: false
    t.string "original_sku", default: "", null: false
    t.string "original_quantity", default: "", null: false
    t.string "normalized_sku", default: "", null: false
    t.string "status", null: false
    t.string "reason"
    t.string "variant_gid"
    t.string "inventory_item_gid"
    t.string "variant_title"
    t.string "product_title"
    t.bigint "preview_available_quantity"
    t.bigint "proposed_quantity"
    t.string "apply_outcome"
    t.string "apply_reason"
    t.bigint "sync_batch_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["import_id", "normalized_sku"], name: "index_import_rows_on_import_id_and_normalized_sku"
    t.index ["import_id", "row_number"], name: "index_import_rows_on_import_id_and_row_number", unique: true
    t.index ["import_id", "status"], name: "index_import_rows_on_import_id_and_status"
    t.index ["import_id"], name: "index_import_rows_on_import_id"
    t.index ["shop_id"], name: "index_import_rows_on_shop_id"
  end

  create_table "imports", force: :cascade do |t|
    t.bigint "shop_id", null: false
    t.bigint "supplier_mapping_id"
    t.string "state", default: "uploaded", null: false
    t.string "encoding"
    t.string "delimiter"
    t.boolean "has_header"
    t.boolean "header_confirmation_required", default: false, null: false
    t.text "dialect_warnings"
    t.jsonb "headers", default: [], null: false
    t.jsonb "sample_rows", default: [], null: false
    t.integer "estimated_data_rows", default: 0, null: false
    t.string "suggested_sku_column"
    t.string "suggested_quantity_column"
    t.string "suggestion_confidence"
    t.boolean "mapping_requires_confirmation", default: true, null: false
    t.string "sku_column"
    t.string "quantity_column"
    t.string "supplier_name"
    t.string "mapping_fingerprint"
    t.boolean "mapping_reused", default: false, null: false
    t.string "original_filename"
    t.string "content_type"
    t.bigint "byte_size"
    t.datetime "last_user_activity_at"
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "sku_index_refresh_id"
    t.string "normalization_fingerprint"
    t.boolean "strip_leading_zeros", default: false, null: false
    t.boolean "strip_dashes", default: false, null: false
    t.datetime "preview_built_at"
    t.string "preview_location_gid"
    t.string "preview_location_name"
    t.integer "matched_count", default: 0, null: false
    t.integer "unmatched_count", default: 0, null: false
    t.integer "ambiguous_count", default: 0, null: false
    t.integer "invalid_count", default: 0, null: false
    t.integer "eligible_count", default: 0, null: false
    t.integer "distinct_sku_count", default: 0, null: false
    t.datetime "apply_confirmed_at"
    t.bigint "active_sync_log_id"
    t.string "apply_lock_token"
    t.integer "sku_column_index"
    t.integer "quantity_column_index"
    t.index ["apply_lock_token"], name: "index_imports_on_apply_lock_token", unique: true, where: "(apply_lock_token IS NOT NULL)"
    t.index ["shop_id", "created_at"], name: "index_imports_on_shop_id_and_created_at"
    t.index ["shop_id", "state"], name: "index_imports_on_shop_id_and_state"
    t.index ["shop_id"], name: "index_imports_on_shop_id"
    t.index ["sku_index_refresh_id"], name: "index_imports_on_sku_index_refresh_id"
    t.index ["supplier_mapping_id"], name: "index_imports_on_supplier_mapping_id"
  end

  create_table "processed_webhooks", force: :cascade do |t|
    t.string "webhook_id", null: false
    t.string "topic", null: false
    t.string "shop_domain", null: false
    t.datetime "created_at", null: false
    t.index ["webhook_id"], name: "index_processed_webhooks_on_webhook_id", unique: true
  end

  create_table "shop_settings", force: :cascade do |t|
    t.bigint "shop_id", null: false
    t.string "location_gid"
    t.string "location_name"
    t.datetime "location_verified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["shop_id"], name: "index_shop_settings_on_shop_id", unique: true
  end

  create_table "shop_variant_skus", force: :cascade do |t|
    t.bigint "shop_id", null: false
    t.bigint "sku_index_refresh_id", null: false
    t.string "variant_gid", null: false
    t.string "inventory_item_gid", null: false
    t.string "raw_sku", default: "", null: false
    t.string "normalized_key", default: "", null: false
    t.string "normalization_fingerprint", null: false
    t.string "variant_title"
    t.string "product_title"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["shop_id", "normalization_fingerprint"], name: "idx_on_shop_id_normalization_fingerprint_1e1c0813bd"
    t.index ["shop_id", "normalized_key"], name: "index_shop_variant_skus_on_shop_id_and_normalized_key"
    t.index ["shop_id", "variant_gid"], name: "index_shop_variant_skus_on_shop_id_and_variant_gid", unique: true
    t.index ["shop_id"], name: "index_shop_variant_skus_on_shop_id"
    t.index ["sku_index_refresh_id"], name: "index_shop_variant_skus_on_sku_index_refresh_id"
  end

  create_table "shops", force: :cascade do |t|
    t.string "shopify_domain", null: false
    t.string "shopify_token", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "access_scopes", default: "", null: false
    t.datetime "expires_at"
    t.string "refresh_token"
    t.datetime "refresh_token_expires_at"
    t.datetime "uninstalled_at"
    t.index ["shopify_domain"], name: "index_shops_on_shopify_domain", unique: true
    t.index ["uninstalled_at"], name: "index_shops_on_uninstalled_at"
  end

  create_table "sku_index_refreshes", force: :cascade do |t|
    t.bigint "shop_id", null: false
    t.string "normalization_fingerprint", null: false
    t.string "status", default: "pending", null: false
    t.integer "variant_count", default: 0, null: false
    t.datetime "refreshed_at"
    t.string "bulk_operation_id"
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["shop_id", "normalization_fingerprint", "status"], name: "idx_on_shop_id_normalization_fingerprint_status_b602ad83ec"
    t.index ["shop_id"], name: "index_sku_index_refreshes_on_shop_id"
  end

  create_table "supplier_mappings", force: :cascade do |t|
    t.bigint "shop_id", null: false
    t.string "name", null: false
    t.string "fingerprint", null: false
    t.string "sku_column", null: false
    t.string "quantity_column", null: false
    t.boolean "has_header", default: true, null: false
    t.string "encoding"
    t.string "delimiter"
    t.boolean "strip_leading_zeros", default: false, null: false
    t.boolean "strip_dashes", default: false, null: false
    t.jsonb "dialect_overrides", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "sku_column_index"
    t.integer "quantity_column_index"
    t.index ["shop_id", "fingerprint"], name: "index_supplier_mappings_on_shop_id_and_fingerprint"
    t.index ["shop_id", "name"], name: "index_supplier_mappings_on_shop_id_and_name", unique: true
    t.index ["shop_id"], name: "index_supplier_mappings_on_shop_id"
  end

  create_table "sync_batches", force: :cascade do |t|
    t.bigint "shop_id", null: false
    t.bigint "import_id", null: false
    t.bigint "sync_log_id", null: false
    t.bigint "import_row_id"
    t.integer "batch_sequence", null: false
    t.string "idempotency_key", null: false
    t.string "reference_document_uri", null: false
    t.string "api_version", null: false
    t.jsonb "payload", default: {}, null: false
    t.string "state", default: "pending", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "first_sent_at"
    t.datetime "last_attempt_at"
    t.jsonb "response_metadata", default: {}, null: false
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["idempotency_key"], name: "index_sync_batches_on_idempotency_key", unique: true
    t.index ["import_id", "batch_sequence"], name: "index_sync_batches_on_import_id_and_batch_sequence", unique: true
    t.index ["import_id"], name: "index_sync_batches_on_import_id"
    t.index ["import_row_id"], name: "index_sync_batches_on_import_row_id"
    t.index ["shop_id", "state"], name: "index_sync_batches_on_shop_id_and_state"
    t.index ["shop_id"], name: "index_sync_batches_on_shop_id"
    t.index ["sync_log_id"], name: "index_sync_batches_on_sync_log_id"
  end

  create_table "sync_log_rows", force: :cascade do |t|
    t.bigint "sync_log_id", null: false
    t.bigint "import_row_id"
    t.integer "row_number", null: false
    t.string "original_sku", default: "", null: false
    t.string "original_quantity", default: "", null: false
    t.string "status", null: false
    t.string "reason"
    t.string "variant_gid"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["import_row_id"], name: "index_sync_log_rows_on_import_row_id"
    t.index ["sync_log_id", "row_number"], name: "index_sync_log_rows_on_sync_log_id_and_row_number"
    t.index ["sync_log_id"], name: "index_sync_log_rows_on_sync_log_id"
  end

  create_table "sync_logs", force: :cascade do |t|
    t.bigint "shop_id", null: false
    t.bigint "import_id", null: false
    t.string "supplier_name"
    t.string "api_version", null: false
    t.string "location_gid", null: false
    t.string "location_name"
    t.jsonb "normalization_rules", default: {}, null: false
    t.jsonb "counts", default: {}, null: false
    t.string "acting_user"
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["import_id"], name: "index_sync_logs_on_import_id"
    t.index ["shop_id", "created_at"], name: "index_sync_logs_on_shop_id_and_created_at"
    t.index ["shop_id"], name: "index_sync_logs_on_shop_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "import_rows", "imports"
  add_foreign_key "import_rows", "shops"
  add_foreign_key "imports", "shops"
  add_foreign_key "imports", "sku_index_refreshes"
  add_foreign_key "imports", "supplier_mappings"
  add_foreign_key "shop_settings", "shops"
  add_foreign_key "shop_variant_skus", "shops"
  add_foreign_key "shop_variant_skus", "sku_index_refreshes"
  add_foreign_key "sku_index_refreshes", "shops"
  add_foreign_key "supplier_mappings", "shops"
  add_foreign_key "sync_batches", "import_rows", on_delete: :nullify
  add_foreign_key "sync_batches", "imports"
  add_foreign_key "sync_batches", "shops"
  add_foreign_key "sync_batches", "sync_logs"
  add_foreign_key "sync_log_rows", "import_rows", on_delete: :nullify
  add_foreign_key "sync_log_rows", "sync_logs"
  add_foreign_key "sync_logs", "imports"
  add_foreign_key "sync_logs", "shops"
end
