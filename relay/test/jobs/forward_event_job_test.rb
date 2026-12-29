require "test_helper"

class ForwardEventJobTest < ActiveJob::TestCase
  include ActionCable::TestHelper

  test "broadcasts the event, with its secret restored, on the endpoint's CLI stream" do
    endpoint, = Endpoint.provision!(name: "laptop")
    event = endpoint.events.create!(
      moyasar_event_id: "evt_1", event_type: "payment_paid", received_at: Time.current,
      payload: { "id" => "evt_1", "data" => { "id" => "pay_1" } }
    )

    assert_broadcast_on(ForwardChannel.broadcasting_for(endpoint), event.to_cli_message.as_json) do
      ForwardEventJob.perform_now(event)
    end
  end
end
