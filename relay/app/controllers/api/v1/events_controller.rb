module Api
  module V1
    class EventsController < BaseController
      DEFAULT_LIMIT = 20
      MAX_LIMIT = 100

      def index
        limit = params.fetch(:limit, DEFAULT_LIMIT).to_i.clamp(1, MAX_LIMIT)
        events = current_endpoint.events.recent.includes(:deliveries).limit(limit)
        render json: { events: events.map(&:summary) }
      end

      # Sends a stored event to the connected CLIs again, e.g. after fixing a bug in the local app.
      def replay
        event = current_endpoint.events.find_by(id: params[:id])
        return render json: { error: "event not found" }, status: :not_found unless event

        ForwardEventJob.perform_later(event)
        render json: { replayed: event.id }, status: :accepted
      end
    end
  end
end
