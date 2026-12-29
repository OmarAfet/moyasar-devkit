module Endpoints
  # Registers this endpoint's URL as a webhook in the endpoint's Moyasar sandbox account.
  class WebhookRegistrationsController < BaseController
    def create
      url = request.base_url + @endpoint.webhook_path
      unless url.start_with?("https://")
        return back(alert: "Moyasar can only reach a public HTTPS URL, and #{url} is not one. Deploy the relay first.")
      end

      client = @endpoint.moyasar_client
      if (existing = client.list_webhooks.find { |hook| hook["url"] == url })
        return back(notice: "Already registered in Moyasar (webhook #{existing['id']}).")
      end

      hook = client.create_webhook(url: url, shared_secret: @endpoint.shared_secret)
      note = hook["verified"] == false ? " Moyasar will send a verification code; the relay verifies it automatically." : ""
      back(notice: "Registered webhook #{hook['id']} in Moyasar.#{note}")
    rescue Moyasar::Client::Error => e
      back(alert: e.message)
    end
  end
end
