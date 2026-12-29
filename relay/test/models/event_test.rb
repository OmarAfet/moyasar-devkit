require "test_helper"

class EventTest < ActiveSupport::TestCase
  setup { @endpoint, = Endpoint.provision!(name: "laptop") }

  def create_event(**attrs)
    @endpoint.events.create!(
      moyasar_event_id: SecureRandom.uuid, event_type: "payment_paid", received_at: Time.current,
      payload: { "type" => "payment_paid", "data" => { "id" => "pay_1", "status" => "paid" } },
      **attrs
    )
  end

  test "forward_body puts the endpoint's secret back as secret_token" do
    event = create_event

    assert_nil event.payload["secret_token"]
    assert_equal @endpoint.shared_secret, event.forward_body["secret_token"]
    assert_equal "pay_1", event.forward_body.dig("data", "id")
  end

  test "verification_code comes only from webhook_verification events" do
    verification = create_event(event_type: "webhook_verification",
                                payload: { "data" => { "verification_code" => "482913" } })

    assert_equal "482913", verification.verification_code
    assert_nil create_event.verification_code
  end

  test "moyasar_event_id is unique per endpoint, not across endpoints" do
    create_event(moyasar_event_id: "evt_same")
    assert_raises(ActiveRecord::RecordInvalid) { create_event(moyasar_event_id: "evt_same") }

    other, = Endpoint.provision!(name: "other")
    assert other.events.create!(moyasar_event_id: "evt_same", event_type: "payment_paid", received_at: Time.current)
  end
end
