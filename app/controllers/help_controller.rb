# frozen_string_literal: true

class HelpController < AuthenticatedController
  include ShopScoped

  layout "embedded_app"

  def show
  end
end
