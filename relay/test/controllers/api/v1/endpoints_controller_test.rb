require "test_helper"

class Api::V1::EndpointsControllerTest < ActionDispatch::IntegrationTest
  test "returns the webhook URL and shared secret of the token's endpoint" do
    endpoint, token = Endpoint.provision!(name: "laptop")
    get api_v1_endpoint_path, headers: { "Authorization" => "Bearer #{token}" }

    assert_response :ok
    assert_equal "http://www.example.com#{endpoint.webhook_path}", response.parsed_body["webhook_url"]
    assert_equal endpoint.shared_secret, response.parsed_body["shared_secret"]
  end

  test "rejects a wrong token" do
    get api_v1_endpoint_path, headers: { "Authorization" => "Bearer mdk_wrong" }
    assert_response :unauthorized
  end
end
