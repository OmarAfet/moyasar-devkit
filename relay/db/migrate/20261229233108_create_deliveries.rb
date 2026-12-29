# What a developer's local app answered when the CLI forwarded an event to it.
class CreateDeliveries < ActiveRecord::Migration[8.1]
  def change
    create_table :deliveries do |t|
      t.references :event, null: false, foreign_key: true
      t.string :target_url, null: false
      t.integer :status_code
      t.integer :duration_ms
      t.string :error
      t.timestamps
    end
  end
end
