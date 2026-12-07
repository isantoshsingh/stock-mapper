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
      enqueue_waiting_previews!
      redirect_to settings_location_path, notice: "Inventory location saved."
    rescue ArgumentError => e
      redirect_to settings_location_path, alert: e.message
    rescue Locations::Fetcher::ShopifyQueryError
      redirect_to settings_location_path, alert: "Could not verify location with Shopify."
    end

    private

    # Mapping can complete before a location is chosen; kick those imports now.
    def enqueue_waiting_previews!
      current_shop.imports.where(state: "mapped").find_each do |import|
        next if import.sku_column.blank? || import.quantity_column.blank?

        import.update!(state: "matching", error_message: nil, last_user_activity_at: Time.current)
        Imports::PreviewEnqueuer.call(import)
      end
    end
  end
end
