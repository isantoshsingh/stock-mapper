# frozen_string_literal: true

class AddColumnIndexesToMappings < ActiveRecord::Migration[8.0]
  def change
    add_column :imports, :sku_column_index, :integer
    add_column :imports, :quantity_column_index, :integer
    add_column :supplier_mappings, :sku_column_index, :integer
    add_column :supplier_mappings, :quantity_column_index, :integer
  end
end
