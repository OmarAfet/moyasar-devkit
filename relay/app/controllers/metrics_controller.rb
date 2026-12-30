# Prometheus scrape target. Prometheus sends `Authorization: Bearer <METRICS_TOKEN>`
# (deploy/monitoring/prometheus.yml). Without a configured token the page does not exist.
class MetricsController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods

  def show
    expected = Rails.configuration.x.metrics_token
    return head :not_found if expected.blank?

    authorized = authenticate_with_http_token do |token, _options|
      ActiveSupport::SecurityUtils.secure_compare(token, expected)
    end
    return head :unauthorized unless authorized

    render plain: RelayMetrics.render, content_type: Prometheus::Client::Formats::Text::CONTENT_TYPE
  end
end
