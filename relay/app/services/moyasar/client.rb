require "net/http"

module Moyasar
  # A small client for the Moyasar API, on Net::HTTP (no extra gems).
  #
  # Why not the official gem: Moyasar archived its server libraries on 2025-06-26, and the last
  # moyasar gem (0.9.0, 2021) fails on Ruby 3.4: every call raises NameError (OpenStruct is no
  # longer loaded) and Payment.create raises NoMethodError. Checked on 2026-12-30.
  #
  # Auth is HTTP Basic: the secret key is the username, the password is empty.
  class Client
    BASE_URL = "https://api.moyasar.com/v1".freeze

    # Events a new webhook subscribes to (from GET /v1/webhooks/available_events).
    DEFAULT_EVENTS = %w[
      payment_paid payment_failed payment_refunded payment_voided
      payment_authorized payment_captured payment_verified payment_abandoned
    ].freeze

    class Error < StandardError
      attr_reader :status, :type

      def initialize(message, status: nil, type: nil)
        super(message)
        @status = status
        @type = type
      end
    end

    def initialize(secret_key: nil, publishable_key: nil, base_url: BASE_URL)
      @secret_key = secret_key
      @publishable_key = publishable_key
      @base_url = base_url
    end

    def list_webhooks
      request(:get, "/webhooks", auth: :secret).fetch("webhooks")
    end

    def create_webhook(url:, shared_secret:, events: DEFAULT_EVENTS)
      request(:post, "/webhooks", auth: :secret,
              body: { http_method: "post", url: url, shared_secret: shared_secret, events: events })
    end

    def verify_webhook(id, code)
      request(:post, "/webhooks/#{id}/verify", auth: :secret, body: { code: code })
    end

    def delete_webhook(id)
      request(:delete, "/webhooks/#{id}", auth: :secret)
    end

    def attempts
      request(:get, "/webhooks/attempts", auth: :secret).fetch("webhook_attempts")
    end

    # Starts an STC Pay payment. Like a browser checkout, it uses the publishable key in the body.
    def create_stcpay_payment(amount:, description:, mobile:)
      request(:post, "/payments", body: {
        publishable_api_key: required(@publishable_key, "publishable"),
        amount: amount, currency: "SAR", description: description,
        source: { type: "stcpay", mobile: mobile }
      })
    end

    # Completes an STC Pay payment with the OTP. Only Moyasar URLs are followed.
    def submit_stcpay_otp(transaction_url, otp)
      unless transaction_url.to_s.start_with?("https://api.moyasar.com/")
        raise Error, "unexpected transaction_url host; refusing to send the OTP there"
      end

      request(:post, transaction_url, body: { otp_value: otp })
    end

    def refund(payment_id, amount: nil)
      request(:post, "/payments/#{payment_id}/refund", auth: :secret, body: { amount: amount }.compact)
    end

    private

    def required(key, kind)
      key.presence || raise(Error, "no Moyasar #{kind} key is set for this endpoint")
    end

    def request(method, path_or_url, auth: nil, body: nil)
      uri = URI(path_or_url.start_with?("https://") ? path_or_url : "#{@base_url}#{path_or_url}")
      req = Net::HTTP.const_get(method.to_s.capitalize).new(uri)
      req["Accept"] = "application/json"
      req["User-Agent"] = "moyasar-devkit-relay"
      req.basic_auth(required(@secret_key, "secret"), "") if auth == :secret
      if body
        req["Content-Type"] = "application/json"
        req.body = body.to_json
      end

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                 open_timeout: 5, read_timeout: 15) { |http| http.request(req) }
      parse(response)
    rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError => e
      raise Error, "could not reach Moyasar: #{e.class}"
    end

    def parse(response)
      data = response.body.present? ? JSON.parse(response.body) : {}
      return data if response.is_a?(Net::HTTPSuccess)

      raise Error.new("Moyasar answered HTTP #{response.code}: #{data['message'] || 'no message'}",
                      status: response.code.to_i, type: data["type"])
    rescue JSON::ParserError
      raise Error.new("Moyasar answered HTTP #{response.code} with a non-JSON body", status: response.code.to_i)
    end
  end
end
