# frozen_string_literal: true

module Settings
  class LocationsController < AuthenticatedController
    include ShopScoped

    layout "embedded_app"

    def show
      @setting = current_shop.setting
      @locations = Locations::Fetcher.new(current_shop).call
    rescue Locations::Fetcher::ShopifyQueryError => e
      Rails.logger.error(event: "locations.fetch_failed", shop_id: current_shop.id, error: e.class.name)
      flash.now[:alert] = "Could not load locations from Shopify. Try again."
      @locations = []
    end

    def update
      Locations::Selector.new(current_shop, location_gid: params.require(:location_gid)).call
      redirect_to settings_location_path, notice: "Inventory location saved."
    rescue ArgumentError => e
      redirect_to settings_location_path, alert: e.message
    rescue Locations::Fetcher::ShopifyQueryError
      redirect_to settings_location_path, alert: "Could not verify location with Shopify."
    end
  end
end
