require "test_helper"

class EndpointsControllerTest < ActionDispatch::IntegrationTest
  ADMIN_ENV = %w[RELAY_ADMIN_USER RELAY_ADMIN_PASSWORD].freeze

  setup do
    @saved_env = ENV.to_h.slice(*ADMIN_ENV)
    ENV["RELAY_ADMIN_USER"] = "admin"
    ENV["RELAY_ADMIN_PASSWORD"] = "test-password"
  end

  teardown do
    ADMIN_ENV.each { |key| @saved_env.key?(key) ? ENV[key] = @saved_env[key] : ENV.delete(key) }
  end

  def admin
    { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "test-password") }
  end

  test "is closed (403) when admin credentials are not configured" do
    ENV.delete("RELAY_ADMIN_PASSWORD")
    get endpoints_path, headers: admin
    assert_response :forbidden
  end

  test "asks for basic auth" do
    get endpoints_path
    assert_response :unauthorized
  end

  test "creates an endpoint and shows the CLI token only once" do
    assert_difference("Endpoint.count") do
      post endpoints_path, params: { endpoint: { name: "laptop" } }, headers: admin
    end
    assert_response :created
    assert_match "mdk_", response.body

    get endpoint_path(Endpoint.sole), headers: admin
    assert_response :ok
    assert_no_match "mdk_", response.body
  end
end
