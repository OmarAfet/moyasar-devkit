# Dashboard actions on one endpoint (sandbox keys, webhook registration, test events).
module Endpoints
  class BaseController < ApplicationController
    include AdminAuthentication

    before_action :set_endpoint

    private

    def set_endpoint
      @endpoint = Endpoint.find(params[:endpoint_id])
    end

    def back(notice: nil, alert: nil)
      redirect_to endpoint_path(@endpoint), notice: notice, alert: alert
    end
  end
end
