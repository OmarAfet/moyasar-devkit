# Pushes one stored event to every CLI connected to its endpoint.
# It runs on Sidekiq, so the webhook request returns 200 to Moyasar at once.
class ForwardEventJob < ApplicationJob
  queue_as :default

  def perform(event)
    ForwardChannel.broadcast_to(event.endpoint, event.to_cli_message)
  end
end
