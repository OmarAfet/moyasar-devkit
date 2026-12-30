require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
# require "active_storage/engine"
require "action_controller/railtie"
# require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Relay
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Don't generate system test files.
    config.generators.system_tests = nil

    # Background jobs run on Sidekiq + Redis, the stack Moyasar names in its job posts.
    # Rails 8 defaults to Solid Queue; this app was generated with --skip-solid on purpose.
    config.active_job.queue_adapter = :sidekiq

    # Endpoint#shared_secret is encrypted at rest. A server sets the keys as env vars, so it needs
    # no credentials file; a developer machine reads them from config/credentials.yml.enc.
    %w[primary_key deterministic_key key_derivation_salt].each do |name|
      value = ENV["ACTIVE_RECORD_ENCRYPTION_#{name.upcase}"]
      config.active_record.encryption.public_send("#{name}=", value) if value.present?
    end

    # Webhook requests allowed per endpoint per minute (Rails 8 built-in rate limiting).
    config.x.webhook_rate_limit = ENV.fetch("WEBHOOK_RATE_LIMIT", 120).to_i

    # Bearer token Prometheus sends to /metrics. Unset means /metrics answers 404: metric labels
    # name controllers and queues, which a public page should not show.
    config.x.metrics_token = ENV["METRICS_TOKEN"].presence
  end
end
