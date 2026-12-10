# frozen_string_literal: true

class CreateProcessedWebhooks < ActiveRecord::Migration[8.0]
  def change
    create_table :processed_webhooks do |t|
      t.string :webhook_id, null: false
      t.string :topic, null: false
      t.string :shop_domain, null: false
      t.datetime :created_at, null: false
    end

    add_index :processed_webhooks, :webhook_id, unique: true
  end
end
