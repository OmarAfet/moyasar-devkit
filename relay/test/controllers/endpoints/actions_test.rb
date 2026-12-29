require "test_helper"

class Endpoints::ActionsTest < ActionDispatch::IntegrationTest
  ADMIN_ENV = %w[RELAY_ADMIN_USER RELAY_ADMIN_PASSWORD].freeze
  BASE = Moyasar::Client::BASE_URL

  setup do
    @saved_env = ENV.to_h.slice(*ADMIN_ENV)
    ENV["RELAY_ADMIN_USER"] = "admin"
    ENV["RELAY_ADMIN_PASSWORD"] = "test-password"
    @endpoint, = Endpoint.provision!(name: "laptop")
  end

  teardown do
    ADMIN_ENV.each { |key| @saved_env.key?(key) ? ENV[key] = @saved_env[key] : ENV.delete(key) }
  end

  def admin
    { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "test-password") }
  end

  def save_keys(secret, publishable)
    patch endpoint_moyasar_keys_path(@endpoint), headers: admin,
          params: { moyasar_keys: { secret_key: secret, publishable_key: publishable } }
  end

  test "saves sandbox keys, encrypted" do
    save_keys("sk_test_abc", "pk_test_xyz")

    assert_redirected_to endpoint_path(@endpoint)
    assert_equal "sk_test_abc", @endpoint.reload.moyasar_secret_key
    stored = ActiveRecord::Base.connection.select_value(
      ActiveRecord::Base.sanitize_sql([ "SELECT moyasar_secret_key FROM endpoints WHERE id = ?", @endpoint.id ])
    )
    assert_not_includes stored, "sk_test_abc"
  end

  test "refuses live keys" do
    save_keys("sk_live_abc", "pk_live_xyz")

    assert_nil @endpoint.reload.moyasar_secret_key
    assert_match "sandbox key", flash[:alert]
  end

  test "will not register a webhook URL that is not public HTTPS" do
    @endpoint.update!(moyasar_secret_key: "sk_test_abc", moyasar_publishable_key: "pk_test_xyz")
    post endpoint_webhook_registration_path(@endpoint), headers: admin

    assert_match "public HTTPS", flash[:alert]
    assert_not_requested :any, /api\.moyasar\.com/
  end

  test "registers the webhook in Moyasar when the relay runs on HTTPS" do
    https!
    @endpoint.update!(moyasar_secret_key: "sk_test_abc", moyasar_publishable_key: "pk_test_xyz")
    stub_request(:get, "#{BASE}/webhooks").to_return(headers: { "Content-Type" => "application/json" }, body: { webhooks: [] }.to_json)
    create = stub_request(:post, "#{BASE}/webhooks")
      .with(body: hash_including("url" => "https://www.example.com#{@endpoint.webhook_path}", "shared_secret" => @endpoint.shared_secret))
      .to_return(headers: { "Content-Type" => "application/json" }, body: { id: "wh_1", verified: true }.to_json)

    post endpoint_webhook_registration_path(@endpoint), headers: admin

    assert_requested create
    assert_match "Registered webhook wh_1", flash[:notice]
  end

  test "triggers a sandbox payment_paid" do
    @endpoint.update!(moyasar_secret_key: "sk_test_abc", moyasar_publishable_key: "pk_test_xyz")
    otp_url = "https://api.moyasar.com/v1/stc_pays/abc/proceed?otp_token=t"
    stub_request(:post, "#{BASE}/payments").to_return(
      status: 201, headers: { "Content-Type" => "application/json" },
      body: { id: "pay_1", status: "initiated", source: { transaction_url: otp_url } }.to_json
    )
    stub_request(:post, otp_url).to_return(headers: { "Content-Type" => "application/json" }, body: { id: "pay_1", status: "paid" }.to_json)

    post endpoint_test_events_path(@endpoint), headers: admin, params: { kind: "payment_paid" }

    assert_match "pay_1 is paid", flash[:notice]
  end
end
