require "test_helper"

class Moyasar::TestEventTest < ActiveSupport::TestCase
  BASE = Moyasar::Client::BASE_URL
  OTP_URL = "https://api.moyasar.com/v1/stc_pays/abc/proceed?otp_token=t".freeze

  setup do
    client = Moyasar::Client.new(secret_key: "sk_test_abc", publishable_key: "pk_test_xyz")
    @test_event = Moyasar::TestEvent.new(client)
    stub_request(:post, "#{BASE}/payments").to_return(
      status: 201, headers: { "Content-Type" => "application/json" },
      body: { id: "pay_1", status: "initiated", source: { transaction_url: OTP_URL } }.to_json
    )
  end

  def stub_otp(otp, status)
    stub_request(:post, OTP_URL).with(body: { otp_value: otp }.to_json)
                                .to_return(headers: { "Content-Type" => "application/json" }, body: { id: "pay_1", status: status }.to_json)
  end

  test "payment_paid completes STC Pay with OTP 123456" do
    stub_otp("123456", "paid")
    assert_equal "paid", @test_event.trigger("payment_paid")["status"]
  end

  test "payment_failed uses OTP 111111" do
    stub_otp("111111", "failed")
    assert_equal "failed", @test_event.trigger("payment_failed")["status"]
  end

  test "payment_refunded pays, then refunds" do
    stub_otp("123456", "paid")
    refund = stub_request(:post, "#{BASE}/payments/pay_1/refund").to_return(
      headers: { "Content-Type" => "application/json" }, body: { id: "pay_1", status: "refunded" }.to_json
    )

    assert_equal "refunded", @test_event.trigger("payment_refunded")["status"]
    assert_requested refund
  end

  test "rejects an unknown kind" do
    assert_raises(ArgumentError) { @test_event.trigger("payment_lost") }
  end
end
