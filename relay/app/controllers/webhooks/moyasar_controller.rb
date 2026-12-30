# Receives Moyasar webhooks at /hooks/:token, stores them, and queues them for connected CLIs.
#
# Order of checks, cheapest first: route -> size -> JSON -> secret_token -> sandbox only.
# Moyasar has no signature header; the shared secret comes back in the body as secret_token,
# so it is compared in constant time (Moyasar's own plugins do the same).
module Webhooks
  class MoyasarController < ActionController::API
    MAX_BODY_BYTES = 256.kilobytes

    # path_parameters, not params: reading params makes Rails parse the JSON body first, and a
    # broken body would then raise before this controller can answer 400.
    rate_limit to: Rails.configuration.x.webhook_rate_limit, within: 1.minute,
               by: -> { request.path_parameters[:token] }, with: -> { count_and_head(:rate_limited, :too_many_requests) }

    def create
      endpoint = Endpoint.find_by(token: request.path_parameters[:token])
      return count_and_head(:not_found, :not_found) unless endpoint
      return count_and_head(:too_large, :content_too_large) if request.raw_post.bytesize > MAX_BODY_BYTES

      body = JSON.parse(request.raw_post)
      return count_and_head(:bad_request, :bad_request) unless body.is_a?(Hash)
      return count_and_head(:unauthorized, :unauthorized) unless endpoint.secret_matches?(body["secret_token"])

      # This relay is for sandbox data. It never stores a live payment.
      if body["live"] == true
        RelayMetrics.webhook_received(:live_refused)
        return render json: { error: "live events are refused: this relay accepts sandbox (test) events only" },
                      status: :unprocessable_content
      end

      event = store(endpoint, body)
      return count_and_head(:duplicate, :ok) unless event.previously_new_record?

      # If the job cannot be queued (Redis down), drop the event and answer 503: Moyasar's retry
      # then stores and queues it again. Keeping it would make the retry look like a duplicate,
      # and the event would never be forwarded.
      unless enqueue_forward(event)
        event.destroy
        return count_and_head(:queue_unavailable, :service_unavailable)
      end
      VerifyWebhookJob.perform_later(event) if event.event_type == "webhook_verification"
      RelayMetrics.webhook_received(:accepted)
      head :ok
    rescue JSON::ParserError, KeyError, ActionDispatch::Http::Parameters::ParseError
      count_and_head(:bad_request, :bad_request)
    end

    private

    # Counts the result in relay_webhooks_received_total, then answers with the status.
    def count_and_head(result, status)
      RelayMetrics.webhook_received(result)
      head status
    end

    def enqueue_forward(event)
      job = ForwardEventJob.perform_later(event)
      job.respond_to?(:successfully_enqueued?) ? job.successfully_enqueued? : job.present?
    rescue StandardError => e
      Rails.logger.error("[relay] could not queue ForwardEventJob for event #{event.id}: #{e.class}")
      false
    end

    # Moyasar retries a delivery up to 6 times. A known event id returns the stored event, and the
    # unique index settles two retries that arrive at the same moment: one event, one forward.
    def store(endpoint, body)
      moyasar_event_id = body.fetch("id")
      existing = endpoint.events.find_by(moyasar_event_id: moyasar_event_id)
      return existing if existing

      endpoint.events.create!(
        moyasar_event_id: moyasar_event_id,
        event_type: body.fetch("type"),
        live: false,
        payload: body.except("secret_token"),
        received_at: Time.current
      )
    rescue ActiveRecord::RecordNotUnique
      endpoint.events.find_by!(moyasar_event_id: moyasar_event_id)
    rescue ActiveRecord::RecordInvalid => e
      raise unless e.record.errors.of_kind?(:moyasar_event_id, :taken)

      endpoint.events.find_by!(moyasar_event_id: moyasar_event_id)
    end
  end
end
