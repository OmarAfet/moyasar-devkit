# The CLI subscribes here to receive its endpoint's events, and reports back what the local
# app answered (the "ack" action), which the dashboard shows as a delivery.
class ForwardChannel < ApplicationCable::Channel
  def subscribed
    return reject unless endpoint

    stream_for endpoint
  end

  def ack(data)
    event = endpoint.events.find_by(id: data["event_id"])
    return unless event

    event.deliveries.create!(
      target_url: data["target_url"].to_s.first(500),
      status_code: data["status_code"],
      duration_ms: data["duration_ms"],
      error: data["error"].to_s.first(500).presence
    )
  end
end
