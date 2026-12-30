# This configuration file will be evaluated by Puma. The top-level methods that
# are invoked here are part of Puma's configuration DSL. For more information
# about methods provided by the DSL, see https://puma.io/puma/Puma/DSL.html.
#
# Puma starts a configurable number of processes (workers) and each process
# serves each request in a thread from an internal thread pool.
#
# You can control the number of workers using ENV["WEB_CONCURRENCY"]. You
# should only set this value when you want to run 2 or more workers. The
# default is already 1. You can set it to `auto` to automatically start a worker
# for each available processor.
#
# The ideal number of threads per worker depends both on how much time the
# application spends waiting for IO operations and on how much you wish to
# prioritize throughput over latency.
#
# As a rule of thumb, increasing the number of threads will increase how much
# traffic a given process can handle (throughput), but due to CRuby's
# Global VM Lock (GVL) it has diminishing returns and will degrade the
# response time (latency) of the application.
#
# The default is set to 3 threads as it's deemed a decent compromise between
# throughput and latency for the average Rails application.
#
# Any libraries that use a connection pool or another resource pool should
# be configured to provide at least as many connections as the number of
# threads. This includes Active Record's `pool` parameter in `database.yml`.
threads_count = ENV.fetch("RAILS_MAX_THREADS", 3)
threads threads_count, threads_count

# Specifies the `port` that Puma will listen on to receive requests; default is 3000.
port ENV.fetch("PORT", 3000)

# Allow puma to be restarted by `bin/rails restart` command.
plugin :tmp_restart

# Specify the PID file. Defaults to tmp/pids/server.pid in development.
# In other environments, only set the PID file if requested.
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]

# SIDEKIQ_EMBEDDED=1 runs Sidekiq inside this Puma process (Sidekiq 7+ "embedded" mode), for free
# hosts that give one process only. With a second process available, run `bundle exec sidekiq`
# instead (deploy/compose.yaml does), so slow jobs never share threads with web requests.
if ENV["SIDEKIQ_EMBEDDED"] == "1"
  # Single mode only. Render sets WEB_CONCURRENCY, which Puma 7+ reads as a worker count; in
  # cluster mode the stop hook runs inside a signal trap, where Sidekiq cannot take its locks
  # (ThreadError seen on Render, 2026-12-30), and workers would double memory on a 512 MB plan.
  workers 0

  embedded_sidekiq = nil

  after_booted do
    embedded_sidekiq = Sidekiq.configure_embed do |config|
      config.queues = %w[default]
      config.concurrency = Integer(ENV.fetch("SIDEKIQ_CONCURRENCY", 2))
    end
    embedded_sidekiq.run
  end

  # Puma fires this hook from its signal trap, and Ruby forbids taking a Mutex there
  # (Sidekiq#stop does), so Sidekiq stops on a normal thread that the hook waits for.
  after_stopped do
    Thread.new { embedded_sidekiq&.stop }.join
  end
end
