module ApplicationCable
  # Two kinds of clients connect to /cable:
  # - the CLI, with "Authorization: Bearer <cli token>" (identified as an endpoint);
  # - the dashboard in a browser, with the signed cookie set after HTTP basic auth (admin).
  class Connection < ActionCable::Connection::Base
    identified_by :endpoint, :admin

    def connect
      self.endpoint = endpoint_from_bearer
      self.admin = cookies.signed[:relay_admin] == true
      reject_unauthorized_connection unless endpoint || admin
    end

    private

    def endpoint_from_bearer
      header = request.headers["Authorization"].to_s
      return unless header.start_with?("Bearer ")

      Endpoint.find_by_cli_token(header.delete_prefix("Bearer ").strip)
    end
  end
end
