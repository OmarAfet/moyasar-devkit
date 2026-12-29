require "test_helper"

class VerifyWebhookJobTest < ActiveJob::TestCase
  setup do
    @endpoint, = Endpoint.provision!(name: "laptop")
    @event = @endpoint.events.create!(
      moyasar_event_id: "evt_v", event_type: "webhook_verification", received_at: Time.current,
      payload: { "type" => "webhook_verification", "data" => { "webhook_id" => "wh_1", "verification_code" => "482913" } }
    )
  end

  test "sends the code back to Moyasar with the endpoint's sandbox key" do
    @endpoint.update!(moyasar_secret_key: "sk_test_abc", moyasar_publishable_key: "pk_test_xyz")
    verify = stub_request(:post, "#{Moyasar::Client::BASE_URL}/webhooks/wh_1/verify")
      .with(basic_auth: [ "sk_test_abc", "" ], body: { code: "482913" }.to_json)
      .to_return(headers: { "Content-Type" => "application/json" }, body: { id: "wh_1", verified: true }.to_json)

    VerifyWebhookJob.perform_now(@event)
    assert_requested verify
  end

  test "does nothing when the endpoint has no sandbox key" do
    VerifyWebhookJob.perform_now(@event)
    assert_not_requested :any, /api\.moyasar\.com/
  end

  test "the webhook controller queues it for verification events" do
    body = { id: "evt_new", type: "webhook_verification", secret_token: @endpoint.shared_secret, live: false,
             data: { webhook_id: "wh_2", verification_code: "111222" } }
    integration = ActionDispatch::Integration::Session.new(Rails.application)

    assert_enqueued_with(job: VerifyWebhookJob) do
      integration.post "/hooks/#{@endpoint.token}", params: body.to_json, headers: { "CONTENT_TYPE" => "application/json" }
    end
  end
end
