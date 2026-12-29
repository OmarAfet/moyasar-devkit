# HTTP basic auth for the dashboard, with RELAY_ADMIN_USER and RELAY_ADMIN_PASSWORD.
# If either is missing the dashboard is closed (403), so a fresh deploy is never open by default.
# After login a signed, HttpOnly cookie lets the browser's Action Cable connection get live updates.
module AdminAuthentication
  extend ActiveSupport::Concern

  included do
    before_action :require_admin
  end

  private

  def require_admin
    user = ENV["RELAY_ADMIN_USER"].to_s
    password = ENV["RELAY_ADMIN_PASSWORD"].to_s
    return head(:forbidden) if user.empty? || password.empty?

    authenticated = authenticate_with_http_basic do |given_user, given_password|
      # "&" (not "&&") compares both, so timing does not show which one was wrong.
      ActiveSupport::SecurityUtils.secure_compare(given_user, user) &
        ActiveSupport::SecurityUtils.secure_compare(given_password, password)
    end

    if authenticated
      cookies.signed[:relay_admin] = { value: true, httponly: true, same_site: :strict,
                                       secure: request.ssl?, expires: 12.hours }
    else
      request_http_basic_authentication("moyasar-devkit relay")
    end
  end
end
