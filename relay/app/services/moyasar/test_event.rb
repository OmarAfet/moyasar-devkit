module Moyasar
  # Makes Moyasar send a real sandbox event, with no browser step.
  #
  # STC Pay is the one sandbox method that completes fully by API (checked 2026-12-30):
  # any mobile number outside 0515555555-0515555559 starts the payment; OTP 123456 pays it and
  # OTP 111111 fails it. Source: docs.moyasar.com/docs/guides/stc-pay/testing
  class TestEvent
    KINDS = %w[payment_paid payment_failed payment_refunded].freeze
    TEST_MOBILE = "0501234567".freeze
    OTP_PAID = "123456".freeze
    OTP_FAILED = "111111".freeze
    AMOUNT_HALALAS = 100 # 1.00 SAR

    def initialize(client)
      @client = client
    end

    # Returns the final payment hash from Moyasar.
    def trigger(kind)
      raise ArgumentError, "unknown event kind: #{kind}" unless KINDS.include?(kind)

      case kind
      when "payment_paid" then pay(OTP_PAID)
      when "payment_failed" then pay(OTP_FAILED)
      when "payment_refunded"
        paid = pay(OTP_PAID)
        raise Client::Error, "expected a paid payment before the refund, got #{paid['status']}" unless paid["status"] == "paid"

        @client.refund(paid["id"])
      end
    end

    private

    def pay(otp)
      started = @client.create_stcpay_payment(amount: AMOUNT_HALALAS, description: "moyasar-devkit relay (sandbox)", mobile: TEST_MOBILE)
      url = started.dig("source", "transaction_url")
      raise Client::Error, "Moyasar did not start the STC Pay payment (#{started['status']})" if url.blank?

      @client.submit_stcpay_otp(url, otp)
    end
  end
end
