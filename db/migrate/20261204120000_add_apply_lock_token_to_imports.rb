# frozen_string_literal: true

class AddApplyLockTokenToImports < ActiveRecord::Migration[8.1]
  def change
    add_column :imports, :apply_lock_token, :string
    add_index :imports, :apply_lock_token, unique: true, where: "apply_lock_token IS NOT NULL"
  end
end
