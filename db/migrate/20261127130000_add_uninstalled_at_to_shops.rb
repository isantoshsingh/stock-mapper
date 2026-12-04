# frozen_string_literal: true

class AddUninstalledAtToShops < ActiveRecord::Migration[8.1]
  def change
    add_column :shops, :uninstalled_at, :datetime
    add_index :shops, :uninstalled_at
  end
end
