# What the developer's local app answered when the CLI forwarded an event to it.
class Delivery < ApplicationRecord
  belongs_to :event, touch: true

  # Refresh the event's row on the dashboard when the CLI reports a result.
  after_create_commit -> { event.broadcast_replace_later_to event.endpoint, :events }

  validates :target_url, presence: true, length: { maximum: 500 }
  validates :error, length: { maximum: 500 }

  def success?
    status_code.present? && status_code.between?(200, 299)
  end

  def summary
    {
      target_url: target_url,
      status_code: status_code,
      duration_ms: duration_ms,
      error: error,
      at: created_at.iso8601(3)
    }
  end
end
