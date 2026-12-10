# frozen_string_literal: true

class ImportsController < AuthenticatedController
  include ShopScoped

  layout "embedded_app"

  PREVIEW_ROWS_PAGE = 200
  PREVIEW_ROWS_MAX = 2_000

  before_action :set_import, only: %i[
    show confirm_header update_dialect mapping update_mapping
    preview apply reconcile cancel exceptions_report sync_log_report
  ]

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
    if @import.preview_ready? || %w[applied applying].include?(@import.state)
      @import_rows_total = @import.import_rows.count
      @import_rows_limit = preview_rows_limit
      @import_rows = @import.import_rows.order(:row_number).limit(@import_rows_limit)
    end
    @sync_log = @import.sync_logs.order(created_at: :desc).first if @import.state == "applied"
  end

  def confirm_header
    if params[:has_header].nil?
      redirect_to @import, alert: "Choose whether the file has a header row."
      return
    end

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
      sku_column_index: params[:sku_column_index],
      quantity_column_index: params[:quantity_column_index],
      strip_leading_zeros: checkbox_flag(params[:strip_leading_zeros]),
      strip_dashes: checkbox_flag(params[:strip_dashes])
    ).call

    if result.success?
      redirect_to import_path(@import), notice: "Mapping saved. Building inventory preview."
    else
      flash.now[:alert] = result.error
      @suggestion = Mappings::Suggester.new(headers: @import.headers, has_header: @import.has_header).call
      render :mapping, status: :unprocessable_entity
    end
  end

  def preview
    @import.touch_user_activity!

    unless %w[mapped matching_failed preview_ready needs_reconciliation].include?(@import.state)
      redirect_to import_path(@import), alert: "Preview cannot be started in the current state."
      return
    end

    if @import.apply_blocked_without_location?
      redirect_to import_path(@import), alert: "Select an inventory location before preview."
      return
    end

    @import.update!(state: "matching", error_message: nil, last_user_activity_at: Time.current)
    Imports::PreviewEnqueuer.call(@import)
    redirect_to import_path(@import), notice: "Preview build started. Reload shortly for results."
  end

  def apply
    unless ActiveModel::Type::Boolean.new.cast(params[:confirm_apply])
      redirect_to import_path(@import), alert: "Explicit confirmation is required before apply."
      return
    end

    unless @import.can_apply?
      redirect_to import_path(@import), alert: "Apply is not available for this import."
      return
    end

    unless @import.claim_applying!
      redirect_to import_path(@import), alert: "Apply is already in progress or no longer available."
      return
    end

    Inventory::ApplyJob.perform_later(@import.id, acting_user: jwt_shopify_user_id&.to_s)
    redirect_to import_path(@import), notice: "Apply started. Inventory writes run in the background."
  end

  def reconcile
    @import.touch_user_activity!

    unless @import.needs_reconciliation?
      redirect_to import_path(@import), alert: "Reconciliation is only available when apply outcomes are uncertain."
      return
    end

    Inventory::ReconcileJob.perform_later(@import.id)
    redirect_to import_path(@import), notice: "Reconciliation started. Reload shortly for updated outcomes."
  end

  def cancel
    unless %w[mapped matching preview_ready matching_failed].include?(@import.state)
      redirect_to import_path(@import), alert: "This import can no longer be cancelled."
      return
    end

    updated = Import.where(id: @import.id, state: %w[mapped matching preview_ready matching_failed]).update_all(
      state: "cancelled",
      last_user_activity_at: Time.current,
      updated_at: Time.current
    )
    if updated == 1
      redirect_to imports_path, notice: "Import cancelled."
    else
      redirect_to import_path(@import), alert: "This import can no longer be cancelled."
    end
  end

  def exceptions_report
    @import.touch_user_activity!
    csv = Imports::ExceptionsReport.new(@import).call
    send_data csv,
      filename: "import-#{@import.id}-exceptions.csv",
      type: "text/csv; charset=utf-8",
      disposition: "attachment"
  end

  def sync_log_report
    @import.touch_user_activity!
    sync_log = @import.sync_logs.order(created_at: :desc).first
    if sync_log.nil?
      redirect_to import_path(@import), alert: "No sync log is available for this import yet."
      return
    end

    csv = Imports::SyncLogReport.new(sync_log).call
    send_data csv,
      filename: "import-#{@import.id}-sync-log-#{sync_log.id}.csv",
      type: "text/csv; charset=utf-8",
      disposition: "attachment"
  end

  private

  def set_import
    @import = current_shop.imports.find(params[:id])
  end

  def preview_rows_limit
    requested = params[:rows].to_i
    base = requested.positive? ? requested : PREVIEW_ROWS_PAGE
    # Grow in page-sized steps; never below one page or above the hard cap.
    stepped = ((base + PREVIEW_ROWS_PAGE - 1) / PREVIEW_ROWS_PAGE) * PREVIEW_ROWS_PAGE
    stepped.clamp(PREVIEW_ROWS_PAGE, PREVIEW_ROWS_MAX)
  end

  # Unticked checkboxes omit the param; Boolean.cast(nil) is nil and violates null: false columns.
  def checkbox_flag(value)
    ActiveModel::Type::Boolean.new.cast(value) == true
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
    when "mapped", "matching", "preview_ready"
      redirect_to import_path(import), notice: "Saved mapping applied. Building preview."
    else
      redirect_to import_path(import), alert: import.error_message.presence || "Upload processed with issues."
    end
  end
end
