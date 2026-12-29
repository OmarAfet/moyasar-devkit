require "test_helper"

class EndpointTest < ActiveSupport::TestCase
  test "provision! returns the plain CLI token once and stores only its digest" do
    endpoint, cli_token = Endpoint.provision!(name: "laptop")

    assert cli_token.start_with?("mdk_")
    assert_equal Endpoint.digest(cli_token), endpoint.cli_token_digest
    assert_not_includes endpoint.attributes.values.map(&:to_s), cli_token
    assert_equal endpoint, Endpoint.find_by_cli_token(cli_token)
  end

  test "find_by_cli_token returns nil for a blank or wrong token" do
    Endpoint.provision!(name: "laptop")

    assert_nil Endpoint.find_by_cli_token(nil)
    assert_nil Endpoint.find_by_cli_token("")
    assert_nil Endpoint.find_by_cli_token("mdk_wrong")
  end

  test "shared_secret is encrypted at rest" do
    endpoint, = Endpoint.provision!(name: "laptop")
    sql = ActiveRecord::Base.sanitize_sql([ "SELECT shared_secret FROM endpoints WHERE id = ?", endpoint.id ])
    stored = ActiveRecord::Base.connection.select_value(sql)

    assert_not_includes stored, endpoint.shared_secret
  end

  test "secret_matches? accepts only the shared secret" do
    endpoint, = Endpoint.provision!(name: "laptop")

    assert endpoint.secret_matches?(endpoint.shared_secret)
    assert_not endpoint.secret_matches?("wrong")
    assert_not endpoint.secret_matches?(nil)
  end

  test "a name is required" do
    assert_raises(ActiveRecord::RecordInvalid) { Endpoint.provision!(name: "") }
  end
end
