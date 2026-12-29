require "test_helper"

class Moyasar::ClientTest < ActiveSupport::TestCase
  BASE = Moyasar::Client::BASE_URL

  setup do
    @client = Moyasar::Client.new(secret_key: "sk_test_abc", publishable_key: "pk_test_xyz")
  end

  def json(body, status: 200)
    { status: status, body: body.to_json, headers: { "Content-Type" => "application/json" } }
  end

  test "lists webhooks with HTTP Basic auth (secret key, empty password)" do
    stub = stub_request(:get, "#{BASE}/webhooks").with(basic_auth: [ "sk_test_abc", "" ])
                                                  .to_return(json({ webhooks: [ { id: "wh_1", url: "https://r.example/hooks/t" } ] }))

    assert_equal [ "wh_1" ], @client.list_webhooks.map { |hook| hook["id"] }
    assert_requested stub
  end

  test "creates a webhook with the shared secret and the default events" do
    stub = stub_request(:post, "#{BASE}/webhooks")
      .with(body: hash_including("url" => "https://r.example/hooks/t", "shared_secret" => "s3cret", "http_method" => "post"))
      .to_return(json({ id: "wh_1", verified: true }))

    assert_equal "wh_1", @client.create_webhook(url: "https://r.example/hooks/t", shared_secret: "s3cret")["id"]
    assert_requested stub
  end

  test "turns a Moyasar error into Client::Error with status and type" do
    stub_request(:get, "#{BASE}/webhooks").to_return(json({ type: "authentication_error", message: "Invalid key" }, status: 401))

    error = assert_raises(Moyasar::Client::Error) { @client.list_webhooks }
    assert_equal 401, error.status
    assert_equal "authentication_error", error.type
    assert_match "Invalid key", error.message
  end

  test "starts an STC Pay payment with the publishable key in the body, without auth" do
    stub = stub_request(:post, "#{BASE}/payments")
      .with(body: hash_including("publishable_api_key" => "pk_test_xyz", "source" => { "type" => "stcpay", "mobile" => "0501234567" }))
      .to_return(json({ id: "pay_1", status: "initiated", source: { transaction_url: "https://api.moyasar.com/v1/stc_pays/x/proceed?otp_token=t" } }, status: 201))

    payment = @client.create_stcpay_payment(amount: 100, description: "test", mobile: "0501234567")
    assert_equal "initiated", payment["status"]
    assert_requested stub
    assert_not_requested :post, "#{BASE}/payments", headers: { "Authorization" => /Basic/ }
  end

  test "refuses to send an OTP to a host that is not Moyasar" do
    assert_raises(Moyasar::Client::Error) { @client.submit_stcpay_otp("https://evil.example/proceed", "123456") }
  end

  test "needs a secret key for secret-key calls" do
    error = assert_raises(Moyasar::Client::Error) { Moyasar::Client.new.list_webhooks }
    assert_match "secret key", error.message
  end

  test "reports a timeout as Client::Error" do
    stub_request(:get, "#{BASE}/webhooks").to_timeout

    assert_raises(Moyasar::Client::Error) { @client.list_webhooks }
  end
end
