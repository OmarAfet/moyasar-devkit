# Times every controller action for relay_http_request_duration_seconds (see RelayMetrics).
# /metrics itself is left out so scrapes do not count as traffic.
ActiveSupport::Notifications.subscribe("process_action.action_controller") do |event|
  payload = event.payload
  next if payload[:controller] == "MetricsController"

  status = payload[:status] || (payload[:exception] ? 500 : 0)
  RelayMetrics.request_served(
    action: "#{payload[:controller]}##{payload[:action]}",
    method: payload[:method].to_s,
    status: status,
    seconds: event.duration / 1000.0
  )
end
