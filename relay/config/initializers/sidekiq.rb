# Sidekiq, Action Cable and the cache share one Redis (REDIS_URL). One small Redis keeps a
# free-tier deployment simple; each user of Redis has its own key prefix.
redis_config = { url: ENV.fetch("REDIS_URL") { "redis://localhost:6379/1" } }

Sidekiq.configure_server { |config| config.redis = redis_config }
Sidekiq.configure_client { |config| config.redis = redis_config }
