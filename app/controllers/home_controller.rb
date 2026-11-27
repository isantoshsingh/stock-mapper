# frozen_string_literal: true

class HomeController < AuthenticatedController
  include ShopifyApp::EmbeddedApp
  include ShopifyApp::EnsureInstalled
  include ShopifyApp::ShopAccessScopesVerification
  include ShopScoped

  layout "embedded_app"

  def index
    if ShopifyAPI::Context.embedded? && (!params[:embedded].present? || params[:embedded] != "1")
      embedded_url = ShopifyAPI::Auth.embedded_app_url(params[:host]) rescue nil
      redirect_to(embedded_url || ShopifyApp.configuration.root_url, allow_other_host: true)
      return
    end

    @shop_origin = current_shopify_domain
    @host = params[:host]
    @location_configured = current_shop.location_configured?
    @location_name = current_shop.setting.location_name
    @recent_imports = current_shop.imports.order(created_at: :desc).limit(5)
  end
end
