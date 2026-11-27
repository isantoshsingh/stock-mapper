# frozen_string_literal: true

class AddShopSessionColumns < ActiveRecord::Migration[8.1]
  def change
    change_table :shops, bulk: true do |t|
      t.string :access_scopes, default: "", null: false
      t.datetime :expires_at
      t.string :refresh_token
      t.datetime :refresh_token_expires_at
    end
  end
end
