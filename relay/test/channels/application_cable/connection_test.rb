require "test_helper"

class ApplicationCable::ConnectionTest < ActionCable::Connection::TestCase
  test "connects the CLI with a valid Bearer token" do
    endpoint, token = Endpoint.provision!(name: "laptop")
    connect headers: { "Authorization" => "Bearer #{token}" }

    assert_equal endpoint, connection.endpoint
  end

  test "connects the dashboard with the signed admin cookie" do
    cookies.signed[:relay_admin] = true
    connect

    assert connection.admin
  end

  test "rejects a connection with no token or a wrong token" do
    assert_reject_connection { connect }
    assert_reject_connection { connect headers: { "Authorization" => "Bearer mdk_wrong" } }
  end
end
