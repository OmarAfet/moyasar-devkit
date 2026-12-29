# Admin dashboard: create endpoints and watch their events arrive live.
# Access control lives in AdminAuthentication (HTTP basic auth, closed if not configured).
class EndpointsController < ApplicationController
  include AdminAuthentication

  def index
    @endpoints = Endpoint.order(created_at: :desc)
  end

  def show
    @endpoint = Endpoint.find(params[:id])
    @events = @endpoint.events.recent.includes(:deliveries).limit(50)
  end

  def create
    @endpoint, @cli_token = Endpoint.provision!(name: params.require(:endpoint).fetch(:name).to_s.strip)
    @webhook_url = request.base_url + @endpoint.webhook_path
    render :created, status: :created
  rescue ActiveRecord::RecordInvalid => e
    redirect_to endpoints_path, alert: e.record.errors.full_messages.to_sentence
  end
end
