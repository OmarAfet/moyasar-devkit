# JSON API for the CLI. Every request needs "Authorization: Bearer <cli token>".
module Api
  module V1
    class BaseController < ActionController::API
      include ActionController::HttpAuthentication::Token::ControllerMethods

      before_action :authenticate!

      private

      attr_reader :current_endpoint

      def authenticate!
        @current_endpoint = authenticate_with_http_token { |token, _options| Endpoint.find_by_cli_token(token) }
        render json: { error: "invalid or missing CLI token" }, status: :unauthorized unless @current_endpoint
      end
    end
  end
end
