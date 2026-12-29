module Endpoints
  # Saves the endpoint's Moyasar sandbox keys (encrypted at rest; sk_test_/pk_test_ only).
  # A blank field keeps the stored key, so the page never has to show a key again.
  class MoyasarKeysController < BaseController
    def update
      keys = params.require(:moyasar_keys).permit(:secret_key, :publishable_key)
      @endpoint.moyasar_secret_key = keys[:secret_key].strip if keys[:secret_key].present?
      @endpoint.moyasar_publishable_key = keys[:publishable_key].strip if keys[:publishable_key].present?

      if @endpoint.save
        back(notice: "Sandbox keys saved.")
      else
        back(alert: @endpoint.errors.full_messages.to_sentence)
      end
    end
  end
end
