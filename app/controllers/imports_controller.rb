# frozen_string_literal: true

class ImportsController < AuthenticatedController
  include ShopScoped

  layout "embedded_app"

  before_action :set_import, only: %i[show confirm_header update_dialect mapping update_mapping]

  def index
    @imports = current_shop.imports.order(created_at: :desc).limit(50)
  end

  def new
    @import = current_shop.imports.new
  end

  def create
    result = Imports::Creator.new(current_shop, uploaded_file: params[:file]).call
    @import = result.import

    if result.success?
      redirect_after_ingest(@import)
    else
      flash.now[:alert] = result.error
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @import.touch_user_activity!
  end

  def confirm_header
    has_header = ActiveModel::Type::Boolean.new.cast(params[:has_header])
    Imports::HeaderConfirmer.new(@import, has_header: has_header).call
    redirect_after_ingest(@import.reload)
  rescue Imports::HeaderConfirmer::Error => e
    redirect_to @import, alert: e.message
  end

  def update_dialect
    result = Imports::DialectOverride.new(
      @import,
      encoding: params[:encoding],
      delimiter: params[:delimiter]
    ).call

    if result.success?
      redirect_after_ingest(result.import)
    else
      redirect_to @import, alert: result.error
    end
  end

  def mapping
    @import.touch_user_activity!
    @suggestion = Mappings::Suggester.new(
      headers: @import.headers,
      has_header: @import.has_header
    ).call
  end

  def update_mapping
    result = Imports::MappingApplier.new(
      @import,
      supplier_name: params[:supplier_name],
      sku_column: params[:sku_column],
      quantity_column: params[:quantity_column],
      strip_leading_zeros: ActiveModel::Type::Boolean.new.cast(params[:strip_leading_zeros]),
      strip_dashes: ActiveModel::Type::Boolean.new.cast(params[:strip_dashes])
    ).call

    if result.success?
      redirect_to import_path(@import), notice: "Mapping saved. SKU matching will be available in the next release gate."
    else
      flash.now[:alert] = result.error
      @suggestion = Mappings::Suggester.new(headers: @import.headers, has_header: @import.has_header).call
      render :mapping, status: :unprocessable_entity
    end
  end

  private

  def set_import
    @import = current_shop.imports.find(params[:id])
  end

  def redirect_after_ingest(import)
    case import.state
    when "awaiting_header_confirmation"
      redirect_to import_path(import), notice: "Confirm whether the file has a header row."
    when "awaiting_mapping"
      if import.mapping_reused?
        redirect_to import_path(import), notice: "Saved mapping reused."
      else
        redirect_to mapping_import_path(import)
      end
    when "mapped"
      redirect_to import_path(import), notice: "Saved mapping applied."
    else
      redirect_to import_path(import), alert: import.error_message.presence || "Upload processed with issues."
    end
  end
end
