require "test_helper"

class Api::V1::EventsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @endpoint, @token = Endpoint.provision!(name: "laptop")
    @event = @endpoint.events.create!(
      moyasar_event_id: "evt_1", event_type: "payment_paid", received_at: Time.current,
      payload: { "data" => { "id" => "pay_1", "status" => "paid" } }
    )
  end

  def bearer(token = @token)
    { "Authorization" => "Bearer #{token}" }
  end

  test "requires a CLI token" do
    get api_v1_events_path
    assert_response :unauthorized
  end

  test "lists the endpoint's events" do
    get api_v1_events_path, headers: bearer

    assert_response :ok
    assert_equal [ "evt_1" ], response.parsed_body["events"].map { |event| event["moyasar_event_id"] }
    assert_equal "pay_1", response.parsed_body["events"].first["payment_id"]
  end

  test "never shows another endpoint's events" do
    _, other_token = Endpoint.provision!(name: "other")
    get api_v1_events_path, headers: bearer(other_token)

    assert_equal [], response.parsed_body["events"]
  end

  test "replays an event" do
    assert_enqueued_with(job: ForwardEventJob, args: [ @event ]) do
      post replay_api_v1_event_path(@event), headers: bearer
    end
    assert_response :accepted
  end

  test "cannot replay another endpoint's event" do
    _, other_token = Endpoint.provision!(name: "other")
    post replay_api_v1_event_path(@event), headers: bearer(other_token)

    assert_response :not_found
  end
end
