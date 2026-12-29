require "test_helper"

class Webhooks::MoyasarControllerTest < ActionDispatch::IntegrationTest
  setup do
    Rails.cache.clear # rate-limit counters
    @endpoint, = Endpoint.provision!(name: "laptop")
  end

  # Shape of a real Moyasar webhook (docs.moyasar.com webhook reference, checked 2026-12-30).
  def payload(**overrides)
    {
      "id" => SecureRandom.uuid, "type" => "payment_paid", "created_at" => "2026-12-30T00:00:00Z",
      "secret_token" => @endpoint.shared_secret, "account_name" => "testings", "live" => false,
      "data" => { "id" => "pay_123", "status" => "paid", "amount" => 100 }
    }.merge(overrides.transform_keys(&:to_s))
  end

  def post_hook(body, token: @endpoint.token)
    raw = body.is_a?(String) ? body : body.to_json
    post moyasar_hook_path(token), params: raw, headers: { "CONTENT_TYPE" => "application/json" }
  end

  test "stores a valid event without its secret and queues the forward" do
    body = payload

    assert_enqueued_with(job: ForwardEventJob) { post_hook(body) }
    assert_response :ok

    event = @endpoint.events.sole
    assert_equal body["id"], event.moyasar_event_id
    assert_equal "payment_paid", event.event_type
    assert_equal "pay_123", event.payment_id
    assert_nil event.payload["secret_token"]
  end

  test "a retried delivery of the same event is stored and forwarded once" do
    body = payload
    post_hook(body)
    post_hook(body)

    assert_response :ok
    assert_equal 1, @endpoint.events.count
    assert_enqueued_jobs 1, only: ForwardEventJob
  end

  test "rejects a wrong or missing secret_token" do
    post_hook(payload(secret_token: "wrong"))
    assert_response :unauthorized

    post_hook(payload.except("secret_token"))
    assert_response :unauthorized

    assert_equal 0, Event.count
  end

  test "refuses live events and stores nothing" do
    post_hook(payload(live: true))

    assert_response :unprocessable_content
    assert_equal 0, Event.count
  end

  test "returns 404 for an unknown endpoint token" do
    post_hook(payload, token: "unknown")
    assert_response :not_found
  end

  test "returns 400 for invalid JSON, a non-object body, or a missing id" do
    post_hook("{not json")
    assert_response :bad_request

    post_hook("[1, 2]")
    assert_response :bad_request

    post_hook(payload.except("id"))
    assert_response :bad_request
  end

  test "returns 413 for a body over 256 KB" do
    post_hook(payload(data: { "blob" => "x" * 300.kilobytes }))
    assert_response :content_too_large
  end

  test "answers 503 and keeps nothing when the forward job cannot be queued" do
    ForwardEventJob.define_singleton_method(:perform_later) { |*| raise RedisClient::CannotConnectError, "redis down" }
    post_hook(payload)

    assert_response :service_unavailable
    assert_equal 0, Event.count, "the retry must be able to store and queue the event again"
  ensure
    ForwardEventJob.singleton_class.send(:remove_method, :perform_later)
  end

  test "rate limits each endpoint (5 per minute in tests)" do
    5.times { post_hook(payload) }
    assert_response :ok

    post_hook(payload)
    assert_response :too_many_requests
  end
end
