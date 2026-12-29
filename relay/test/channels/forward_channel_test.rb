require "test_helper"

class ForwardChannelTest < ActionCable::Channel::TestCase
  setup { @endpoint, = Endpoint.provision!(name: "laptop") }

  def create_event(endpoint = @endpoint, id: "evt_1")
    endpoint.events.create!(moyasar_event_id: id, event_type: "payment_paid", received_at: Time.current)
  end

  test "subscribes the CLI to its endpoint's stream" do
    stub_connection endpoint: @endpoint, admin: false
    subscribe

    assert subscription.confirmed?
    assert_has_stream_for @endpoint
  end

  test "rejects a subscription without an endpoint" do
    stub_connection endpoint: nil, admin: true
    subscribe

    assert subscription.rejected?
  end

  test "ack records what the local app answered" do
    event = create_event
    stub_connection endpoint: @endpoint, admin: false
    subscribe
    perform :ack, event_id: event.id, target_url: "http://localhost:3000/webhooks", status_code: 200, duration_ms: 12

    delivery = event.deliveries.sole
    assert_equal 200, delivery.status_code
    assert delivery.success?
  end

  test "ack ignores events that belong to another endpoint" do
    other, = Endpoint.provision!(name: "other")
    event = create_event(other, id: "evt_2")
    stub_connection endpoint: @endpoint, admin: false
    subscribe
    perform :ack, event_id: event.id, target_url: "http://localhost:3000/webhooks", status_code: 200

    assert_equal 0, Delivery.count
  end
end
