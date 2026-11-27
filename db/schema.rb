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

ActiveRecord::Schema[8.1].define(version: 2026_11_26_151519) do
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
    t.index ["shop_id", "created_at"], name: "index_imports_on_shop_id_and_created_at"
    t.index ["shop_id", "state"], name: "index_imports_on_shop_id_and_state"
    t.index ["shop_id"], name: "index_imports_on_shop_id"
    t.index ["supplier_mapping_id"], name: "index_imports_on_supplier_mapping_id"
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

  create_table "shops", force: :cascade do |t|
    t.string "shopify_domain", null: false
    t.string "shopify_token", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "access_scopes", default: "", null: false
    t.datetime "expires_at"
    t.string "refresh_token"
    t.datetime "refresh_token_expires_at"
    t.index ["shopify_domain"], name: "index_shops_on_shopify_domain", unique: true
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
    t.index ["shop_id", "fingerprint"], name: "index_supplier_mappings_on_shop_id_and_fingerprint"
    t.index ["shop_id", "name"], name: "index_supplier_mappings_on_shop_id_and_name", unique: true
    t.index ["shop_id"], name: "index_supplier_mappings_on_shop_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "imports", "shops"
  add_foreign_key "imports", "supplier_mappings"
  add_foreign_key "shop_settings", "shops"
  add_foreign_key "supplier_mappings", "shops"
end
