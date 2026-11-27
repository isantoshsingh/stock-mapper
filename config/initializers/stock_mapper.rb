# frozen_string_literal: true

Rails.application.configure do
  config.x.stock_mapper.max_upload_bytes = Integer(ENV.fetch("STOCK_MAPPER_MAX_UPLOAD_BYTES", 25.megabytes))
  config.x.stock_mapper.max_data_rows = Integer(ENV.fetch("STOCK_MAPPER_MAX_DATA_ROWS", 50_000))
end
