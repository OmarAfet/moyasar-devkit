# An endpoint is one public webhook URL (/hooks/:token) that one developer registers in Moyasar.
class CreateEndpoints < ActiveRecord::Migration[8.1]
  def change
    create_table :endpoints do |t|
      t.string :name, null: false
      t.string :token, null: false            # public part of the webhook URL
      t.string :cli_token_digest, null: false # SHA-256 of the CLI token; the token itself is shown once
      t.text :shared_secret, null: false      # Moyasar sends it back as secret_token; encrypted at rest
      t.timestamps
    end
    add_index :endpoints, :token, unique: true
    add_index :endpoints, :cli_token_digest, unique: true
  end
end
