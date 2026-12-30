require "test_helper"

class MetricsControllerTest < ActionDispatch::IntegrationTest
  setup do
    Rails.cache.clear # rate-limit counters
    @endpoint, = Endpoint.provision!(name: "laptop")
  end

  def scrape(token: "test-metrics-token")
    headers = token ? { "Authorization" => "Bearer #{token}" } : {}
    get "/metrics", headers: headers
  end

  def metric_value(name, labels = nil)
    selector = labels ? "#{name}{#{labels}}" : name
    line = response.body.lines.find { |l| l.start_with?("#{selector} ") }
    assert line, "#{selector} not in /metrics"
    line.split.last.to_f
  end

  def post_hook(body)
    post moyasar_hook_path(@endpoint.token), params: body.to_json, headers: { "CONTENT_TYPE" => "application/json" }
  end

  test "needs the bearer token" do
    scrape(token: nil)
    assert_response :unauthorized

    scrape(token: "wrong")
    assert_response :unauthorized
  end

  test "does not exist when no token is configured" do
    original = Rails.configuration.x.metrics_token
    Rails.configuration.x.metrics_token = nil
    scrape
    assert_response :not_found
  ensure
    Rails.configuration.x.metrics_token = original
  end

  test "exposes webhook results, stored events and dependency health in the Prometheus text format" do
    scrape
    before_accepted = metric_value("relay_webhooks_received_total", 'result="accepted"')
    before_unauthorized = metric_value("relay_webhooks_received_total", 'result="unauthorized"')

    post_hook("id" => SecureRandom.uuid, "type" => "payment_paid", "live" => false,
              "secret_token" => @endpoint.shared_secret, "data" => { "id" => "pay_1", "status" => "paid" })
    post_hook("id" => SecureRandom.uuid, "type" => "payment_paid", "secret_token" => "wrong")

    scrape
    assert_response :ok
    assert_match %r{\Atext/plain; version=0\.0\.4}, response.content_type
    assert_equal before_accepted + 1, metric_value("relay_webhooks_received_total", 'result="accepted"')
    assert_equal before_unauthorized + 1, metric_value("relay_webhooks_received_total", 'result="unauthorized"')
    assert_equal 1, metric_value("relay_events_stored")
    assert_operator metric_value("relay_last_event_received_timestamp_seconds"), :>, 0
    assert_equal 1, metric_value("relay_dependency_up", 'dependency="postgresql"')
    assert_equal 1, metric_value("relay_dependency_up", 'dependency="redis"')
  end

  test "labels requests by controller action, never by the secret webhook path" do
    post_hook("id" => SecureRandom.uuid, "type" => "payment_paid", "secret_token" => "wrong")
    scrape

    assert_includes response.body, 'action="Webhooks::MoyasarController#create"'
    assert_not_includes response.body, @endpoint.token
  end
end
