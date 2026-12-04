# frozen_string_literal: true

class NullifyImportRowFksOnDelete < ActiveRecord::Migration[8.1]
  def change
    change_column_null :sync_batches, :import_row_id, true

    remove_foreign_key :sync_batches, :import_rows
    add_foreign_key :sync_batches, :import_rows, on_delete: :nullify

    remove_foreign_key :sync_log_rows, :import_rows
    add_foreign_key :sync_log_rows, :import_rows, on_delete: :nullify
  end
end
