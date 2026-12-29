module Api
  module V1
    # The endpoint behind the CLI token: its webhook URL and the shared secret to give Moyasar.
    class EndpointsController < BaseController
      def show
        render json: {
          name: current_endpoint.name,
          webhook_url: request.base_url + current_endpoint.webhook_path,
          shared_secret: current_endpoint.shared_secret,
          events_count: current_endpoint.events.count
        }
      end
    end
  end
end
