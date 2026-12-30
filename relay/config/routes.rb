Rails.application.routes.draw do
  # Moyasar posts webhooks here. The token routes the request; secret_token in the body proves it.
  post "/hooks/:token", to: "webhooks/moyasar#create", as: :moyasar_hook

  # JSON API for the CLI (Bearer CLI token).
  namespace :api do
    namespace :v1 do
      resource :endpoint, only: :show
      resources :events, only: :index do
        post :replay, on: :member
      end
    end
  end

  # Admin dashboard (HTTP basic auth).
  resources :endpoints, only: %i[index show create] do
    scope module: :endpoints do
      resource :moyasar_keys, only: :update
      resource :webhook_registration, only: :create
      resources :test_events, only: :create
    end
  end
  root "endpoints#index"

  # Health check for load balancers and uptime monitors: 200 if the app boots.
  get "up" => "rails/health#show", as: :rails_health_check

  # Prometheus metrics (Bearer METRICS_TOKEN). Scraped by deploy/monitoring.
  get "metrics" => "metrics#show"
end
