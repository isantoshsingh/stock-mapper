# frozen_string_literal: true

Rails.application.routes.draw do
  root to: "home#index"

  resource :settings_location, only: %i[show update], controller: "settings/locations", path: "settings/location"
  resource :help, only: :show, controller: "help"

  resources :imports, only: %i[index new create show] do
    member do
      patch :confirm_header
      patch :update_dialect
      get :mapping
      patch :mapping, action: :update_mapping
      post :preview
      post :apply
      post :reconcile
      post :cancel
      get :exceptions_report
      get :sync_log_report
    end
  end

  mount ShopifyApp::Engine, at: "/"

  get "up" => "rails/health#show", as: :rails_health_check
end
