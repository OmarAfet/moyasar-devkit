# Optional sandbox keys, so the dashboard can register the webhook and trigger test payments.
# Encrypted at rest (Endpoint encrypts both); only sk_test_/pk_test_ keys pass validation.
class AddMoyasarKeysToEndpoints < ActiveRecord::Migration[8.1]
  def change
    add_column :endpoints, :moyasar_secret_key, :text
    add_column :endpoints, :moyasar_publishable_key, :text
  end
end
