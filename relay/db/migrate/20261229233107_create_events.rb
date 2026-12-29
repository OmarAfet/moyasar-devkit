# One webhook delivery from Moyasar, stored without its secret_token.
class CreateEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :events do |t|
      t.references :endpoint, null: false, foreign_key: true
      t.string :moyasar_event_id, null: false
      t.string :event_type, null: false
      t.boolean :live, null: false, default: false
      t.jsonb :payload, null: false, default: {}
      t.datetime :received_at, null: false
      t.timestamps
    end
    # Moyasar retries a delivery up to 6 times; the unique index makes a retry a no-op.
    add_index :events, %i[endpoint_id moyasar_event_id], unique: true
    add_index :events, %i[endpoint_id received_at]
  end
end
