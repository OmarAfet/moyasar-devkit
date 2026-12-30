require "prometheus/client"
require "prometheus/client/formats/text"

# Prometheus metrics for the relay, exposed at /metrics (MetricsController).
#
# Two kinds:
# - Counters and a histogram that this process updates as requests happen.
# - Gauges read at scrape time from Sidekiq, PostgreSQL and Redis. They are cheap (a few counts)
#   and always current, and they also cover the separate Sidekiq process in deploy/compose.yaml,
#   whose own counters this web process cannot see.
#
# Labels never hold a webhook token or a URL path: /hooks/:token would leak the secret route and
# give one time series per endpoint. Requests are labelled by controller#action instead.
module RelayMetrics
  WEBHOOK_RESULTS = %w[
    accepted duplicate not_found too_large bad_request unauthorized live_refused queue_unavailable
    rate_limited
  ].freeze

  module_function

  def registry
    @registry ||= Prometheus::Client::Registry.new.tap { |registry| register_all(registry) }
  end

  def register_all(registry)
    @webhooks = registry.counter(
      :relay_webhooks_received_total,
      docstring: "Moyasar webhook requests received, by result.",
      labels: [ :result ]
    )
    WEBHOOK_RESULTS.each { |result| @webhooks.increment(by: 0, labels: { result: result }) }

    @requests = registry.histogram(
      :relay_http_request_duration_seconds,
      docstring: "Time to serve an HTTP request, by controller action, method and status class.",
      labels: [ :action, :method, :status ],
      buckets: [ 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5 ]
    )

    @gauges = {
      up: registry.gauge(:relay_dependency_up, docstring: "1 if the dependency answered at the last scrape.",
                                               labels: [ :dependency ]),
      queue_size: registry.gauge(:relay_sidekiq_queue_size, docstring: "Jobs waiting in a Sidekiq queue.",
                                                            labels: [ :queue ]),
      queue_latency: registry.gauge(:relay_sidekiq_queue_latency_seconds,
                                    docstring: "Age of the oldest job in a Sidekiq queue.", labels: [ :queue ]),
      retries: registry.gauge(:relay_sidekiq_retry_size, docstring: "Jobs waiting for a Sidekiq retry."),
      dead: registry.gauge(:relay_sidekiq_dead_size, docstring: "Jobs in the Sidekiq dead set."),
      processes: registry.gauge(:relay_sidekiq_processes, docstring: "Live Sidekiq processes."),
      events: registry.gauge(:relay_events_stored, docstring: "Webhook events stored in PostgreSQL."),
      deliveries: registry.gauge(:relay_deliveries_stored,
                                 docstring: "Forwarding results the CLI reported, by outcome.", labels: [ :outcome ]),
      last_event: registry.gauge(:relay_last_event_received_timestamp_seconds,
                                 docstring: "Unix time of the newest stored event (0 if none).")
    }
  end

  def webhook_received(result)
    registry
    @webhooks.increment(labels: { result: result.to_s })
  end

  def request_served(action:, method:, status:, seconds:)
    registry
    @requests.observe(seconds, labels: { action: action, method: method, status: "#{status.to_i / 100}xx" })
  end

  # Text exposition format 0.0.4, after the scrape-time gauges are refreshed.
  def render
    registry
    collect_database
    collect_sidekiq
    Prometheus::Client::Formats::Text.marshal(registry)
  end

  def collect_database
    @gauges[:events].set(Event.count)
    @gauges[:last_event].set(Event.maximum(:received_at)&.to_f || 0)
    success = Delivery.where(status_code: 200..299).count
    @gauges[:deliveries].set(success, labels: { outcome: "success" })
    @gauges[:deliveries].set(Delivery.count - success, labels: { outcome: "failure" })
    @gauges[:up].set(1, labels: { dependency: "postgresql" })
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.warn("[metrics] PostgreSQL check failed: #{e.class}")
    @gauges[:up].set(0, labels: { dependency: "postgresql" })
  end

  def collect_sidekiq
    require "sidekiq/api"
    Sidekiq::Queue.all.each do |queue|
      @gauges[:queue_size].set(queue.size, labels: { queue: queue.name })
      @gauges[:queue_latency].set(queue.latency, labels: { queue: queue.name })
    end
    @gauges[:retries].set(Sidekiq::RetrySet.new.size)
    @gauges[:dead].set(Sidekiq::DeadSet.new.size)
    @gauges[:processes].set(Sidekiq::ProcessSet.new.size)
    @gauges[:up].set(1, labels: { dependency: "redis" })
  rescue RedisClient::Error, Redis::BaseError => e
    Rails.logger.warn("[metrics] Redis check failed: #{e.class}")
    @gauges[:up].set(0, labels: { dependency: "redis" })
  end
end
