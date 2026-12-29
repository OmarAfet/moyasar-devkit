# One webhook that Moyasar delivered to an endpoint. The payload is stored without secret_token.
class Event < ApplicationRecord
  belongs_to :endpoint
  has_many :deliveries, dependent: :destroy

  validates :moyasar_event_id, :event_type, :received_at, presence: true
  validates :moyasar_event_id, uniqueness: { scope: :endpoint_id }

  scope :recent, -> { order(received_at: :desc) }

  # New events appear on the dashboard without a page reload (Turbo Streams over Action Cable).
  after_create_commit -> { broadcast_prepend_later_to endpoint, :events, target: "events" }

  # The body the CLI forwards: Moyasar's payload with the endpoint's secret put back as
  # secret_token, so the developer's app verifies it exactly as it would in production.
  def forward_body
    payload.merge("secret_token" => endpoint.shared_secret)
  end

  def payment_id
    payload.dig("data", "id")
  end

  def payment_status
    payload.dig("data", "status")
  end

  # Moyasar sends a 6-digit code when a new webhook must be verified before it gets events.
  def verification_code
    payload.dig("data", "verification_code") if event_type == "webhook_verification"
  end

  def last_delivery
    deliveries.max_by(&:created_at)
  end

  # The shape the CLI receives, over Action Cable and from the API.
  def to_cli_message
    {
      type: "event",
      event_id: id,
      moyasar_event_id: moyasar_event_id,
      event_type: event_type,
      received_at: received_at.iso8601(3),
      body: forward_body
    }
  end

  def summary
    {
      id: id,
      moyasar_event_id: moyasar_event_id,
      event_type: event_type,
      payment_id: payment_id,
      payment_status: payment_status,
      verification_code: verification_code,
      webhook_id: (payload.dig("data", "webhook_id") if event_type == "webhook_verification"),
      received_at: received_at.iso8601(3),
      last_delivery: last_delivery&.summary
    }
  end
end
