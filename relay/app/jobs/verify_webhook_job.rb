# Finishes Moyasar's webhook verification without a human: when the 6-digit code arrives as a
# webhook_verification event, send it back with the endpoint's sandbox secret key.
# The event already passed the secret_token check, so the code really came from Moyasar.
class VerifyWebhookJob < ApplicationJob
  queue_as :default
  retry_on Moyasar::Client::Error, wait: 5.seconds, attempts: 3

  def perform(event)
    endpoint = event.endpoint
    webhook_id = event.payload.dig("data", "webhook_id")
    return if endpoint.moyasar_secret_key.blank? || webhook_id.blank? || event.verification_code.blank?

    endpoint.moyasar_client.verify_webhook(webhook_id, event.verification_code)
  end
end
