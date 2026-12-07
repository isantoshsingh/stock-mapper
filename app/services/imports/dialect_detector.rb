# frozen_string_literal: true

require "csv"

module Imports
  class DialectDetector
    DELIMITERS = {
      "," => "comma",
      ";" => "semicolon",
      "\t" => "tab",
      "|" => "pipe"
    }.freeze

    ALLOWED_ENCODINGS = %w[UTF-8 Windows-1252].freeze
    SAMPLE_RECORD_LIMIT = 40
    SAMPLE_ROWS_LIMIT = 10
    READ_CHUNK_BYTES = 64.kilobytes

    Result = Struct.new(
      :encoding,
      :delimiter,
      :has_header,
      :header_confidence,
      :needs_header_confirmation,
      :warnings,
      :headers,
      :sample_rows,
      :estimated_data_rows,
      :error,
      keyword_init: true
    ) do
      def success?
        error.blank?
      end
    end

    def initialize(
      io:,
      max_data_rows: Rails.configuration.x.stock_mapper.max_data_rows,
      max_bytes: Rails.configuration.x.stock_mapper.max_upload_bytes,
      encoding_override: nil,
      delimiter_override: nil,
      has_header_override: nil
    )
      @io = io
      @max_data_rows = max_data_rows
      @max_bytes = max_bytes
      @encoding_override = encoding_override
      @delimiter_override = delimiter_override
      @has_header_override = has_header_override
    end

    def call
      override_error = validate_overrides
      return failure(override_error) if override_error

      raw = read_bounded_bytes
      return failure(raw.error) if raw.error
      return failure("File is empty.") if raw.bytes.blank?

      decoded = decode(raw.bytes)
      return failure(decoded.error) if decoded.error

      delimiter_result = resolve_delimiter(decoded.text)
      parsed = parse_streaming(decoded.text, delimiter_result.delimiter)
      return failure(parsed.error) if parsed.error

      if parsed.preview_rows.empty?
        return failure("CSV contained no usable rows.")
      end

      warnings = delimiter_result.warnings.dup
      warnings.concat(decoded.warnings)
      if parsed.preview_rows.size == 1 && parsed.preview_rows.first.size <= 1
        warnings << "File appears to have a single column; mapping must be chosen carefully."
      end

      header = resolve_header(parsed.preview_rows)
      headers = if header.has_header
        parsed.preview_rows.first.map { |value| value.to_s.strip }
      else
        column_labels(parsed.preview_rows.first&.size || 0)
      end

      data_row_count = if header.has_header
        parsed.total_rows - 1
      else
        parsed.total_rows
      end

      if data_row_count > @max_data_rows
        return failure("File exceeds the maximum of #{@max_data_rows} data rows.")
      end

      sample_source = if header.has_header
        parsed.preview_rows.drop(1)
      else
        parsed.preview_rows
      end
      sample = sample_source.first(SAMPLE_ROWS_LIMIT).map { |row| pad_row(row, headers.size) }

      Result.new(
        encoding: decoded.encoding,
        delimiter: delimiter_result.delimiter,
        has_header: header.has_header,
        header_confidence: header.confidence,
        needs_header_confirmation: header.needs_confirmation,
        warnings: warnings.uniq,
        headers: headers,
        sample_rows: sample,
        estimated_data_rows: [ data_row_count, 0 ].max,
        error: nil
      )
    rescue CSV::MalformedCSVError => e
      failure("Malformed CSV: #{e.message}")
    end

    private

    Decoded = Struct.new(:text, :encoding, :warnings, :error, keyword_init: true)
    DelimiterResult = Struct.new(:delimiter, :warnings, keyword_init: true)
    ParsedStream = Struct.new(:preview_rows, :total_rows, :error, keyword_init: true)
    HeaderResult = Struct.new(:has_header, :confidence, :needs_confirmation, keyword_init: true)
    ReadResult = Struct.new(:bytes, :error, keyword_init: true)

    def validate_overrides
      if @encoding_override.present? && !ALLOWED_ENCODINGS.include?(@encoding_override)
        return "Unsupported encoding. Allowed: #{ALLOWED_ENCODINGS.join(', ')}."
      end

      if !@delimiter_override.nil? && !DELIMITERS.key?(@delimiter_override)
        return "Unsupported delimiter. Allowed: comma, semicolon, tab, pipe."
      end

      unless @has_header_override.nil? || [ true, false ].include?(@has_header_override)
        return "Header override must be true or false."
      end

      nil
    end

    # Reads the full upload up to the configured max. Size is also enforced at upload time;
    # this hard stop prevents analyzing oversized streams if a caller skips that check.
    def read_bounded_bytes
      data = +"".b
      while (chunk = @io.read(READ_CHUNK_BYTES))
        data << chunk
        if data.bytesize > @max_bytes
          return ReadResult.new(bytes: nil, error: "File exceeds the maximum size of #{@max_bytes} bytes.")
        end
      end
      ReadResult.new(bytes: data, error: nil)
    end

    def decode(raw)
      bytes = raw.dup
      if bytes.start_with?("\xEF\xBB\xBF".b)
        bytes = bytes.byteslice(3..)
      end

      if @encoding_override == "UTF-8"
        return decode_as_utf8(bytes, override: true)
      elsif @encoding_override == "Windows-1252"
        return decode_as_windows_1252(bytes, override: true)
      end

      begin
        decode_as_utf8(bytes, override: false)
      rescue EncodingError
        decode_as_windows_1252(bytes, override: false)
      end
    rescue EncodingError
      Decoded.new(text: nil, encoding: nil, warnings: [], error: "Could not decode file as UTF-8 or Windows-1252.")
    end

    def decode_as_utf8(bytes, override:)
      text = bytes.dup.force_encoding(Encoding::UTF_8)
      raise EncodingError unless text.valid_encoding?

      warnings = override ? [ "Encoding overridden to UTF-8." ] : []
      Decoded.new(text: text, encoding: "UTF-8", warnings: warnings, error: nil)
    end

    def decode_as_windows_1252(bytes, override:)
      text = bytes.dup.force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8)
      warnings = if override
        [ "Encoding overridden to Windows-1252." ]
      else
        [ "Assumed Windows-1252 encoding because strict UTF-8 decoding failed." ]
      end
      Decoded.new(text: text, encoding: "Windows-1252", warnings: warnings, error: nil)
    end

    def resolve_delimiter(text)
      if @delimiter_override
        return DelimiterResult.new(
          delimiter: @delimiter_override,
          warnings: [ "Delimiter overridden to #{DELIMITERS[@delimiter_override]}." ]
        )
      end

      detect_delimiter(text)
    end

    def detect_delimiter(text)
      sample = delimiter_sample(text)
      scores = DELIMITERS.keys.map do |delimiter|
        begin
          records = CSV.parse(sample, col_sep: delimiter, liberal_parsing: false)
          records.reject! { |row| row.all? { |cell| cell.to_s.strip.empty? } }
          next [ delimiter, -1 ] if records.empty?

          counts = records.first([ SAMPLE_RECORD_LIMIT, records.size ].min).map(&:size)
          next [ delimiter, -1 ] if counts.any? { |count| count <= 1 }
          next [ delimiter, -1 ] unless counts.uniq.size == 1

          [ delimiter, counts.first ]
        rescue CSV::MalformedCSVError
          [ delimiter, -1 ]
        end
      end

      best = scores.max_by { |(_, score)| score }
      if best.nil? || best.last <= 1
        return DelimiterResult.new(
          delimiter: ",",
          warnings: [ "Could not detect a consistent delimiter; defaulted to comma." ]
        )
      end

      DelimiterResult.new(delimiter: best.first, warnings: [])
    end

    # Prefer complete records inside the sample window so multibyte characters and
    # quoted fields are not split mid-record at the byte boundary.
    def delimiter_sample(text)
      sample = text.byteslice(0, READ_CHUNK_BYTES).to_s
      if sample.encoding == Encoding::UTF_8 && !sample.valid_encoding?
        sample = sample.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "")
      end

      last_nl = last_newline_outside_quotes(sample)
      if last_nl.nil? && text.bytesize > sample.bytesize
        last_nl = last_newline_outside_quotes(text)
        return text[0..last_nl] if last_nl && last_nl > 0

        return text
      end

      return sample[0..last_nl] if last_nl && last_nl > 0

      sample
    end

    def last_newline_outside_quotes(text)
      in_quotes = false
      last = nil
      index = 0
      chars = text.chars

      while index < chars.length
        char = chars[index]
        if char == '"'
          if in_quotes && chars[index + 1] == '"'
            index += 2
            next
          end
          in_quotes = !in_quotes
        elsif char == "\n" && !in_quotes
          last = index
        end
        index += 1
      end

      last
    end

    # Keeps a bounded preview for header detection/samples and counts the rest without
    # retaining every row in memory.
    def parse_streaming(text, delimiter)
      preview_rows = []
      total_rows = 0
      csv = CSV.new(StringIO.new(text), col_sep: delimiter, liberal_parsing: false)

      while (row = csv.shift)
        total_rows += 1
        preview_rows << row if preview_rows.size < SAMPLE_RECORD_LIMIT

        # Fail closed early once we already exceed max data rows even if the first row is a header.
        if total_rows > @max_data_rows + 1
          return ParsedStream.new(
            preview_rows: [],
            total_rows: total_rows,
            error: "File exceeds the maximum of #{@max_data_rows} data rows."
          )
        end
      end

      ParsedStream.new(preview_rows: preview_rows, total_rows: total_rows, error: nil)
    rescue CSV::MalformedCSVError => e
      ParsedStream.new(preview_rows: [], total_rows: 0, error: "Malformed CSV: #{e.message}")
    end

    def resolve_header(preview_rows)
      unless @has_header_override.nil?
        return HeaderResult.new(
          has_header: @has_header_override,
          confidence: "confirmed",
          needs_confirmation: false
        )
      end

      detect_header(preview_rows)
    end

    def detect_header(records)
      first = records.first || []
      rest = records.drop(1)
      dictionary = Mappings::AliasDictionary.new

      alias_hits = first.count { |cell| dictionary.sku_match?(cell) || dictionary.quantity_match?(cell) }
      first_looks_numeric = first.any? { |cell| cell.to_s.match?(/\A-?\d+(\.\d+)?\z/) }
      rest_looks_data = rest.first(5).any? do |row|
        row.any? { |cell| cell.to_s.match?(/\A-?\d+(\.\d+)?\z/) }
      end

      if alias_hits >= 1
        HeaderResult.new(has_header: true, confidence: "high", needs_confirmation: false)
      elsif first_looks_numeric && rest_looks_data
        HeaderResult.new(has_header: false, confidence: "high", needs_confirmation: false)
      elsif first_looks_numeric && rest.empty?
        HeaderResult.new(has_header: false, confidence: "medium", needs_confirmation: true)
      else
        HeaderResult.new(has_header: nil, confidence: "low", needs_confirmation: true)
      end
    end

    def column_labels(count)
      count.times.map { |index| "Column #{column_letter(index)}" }
    end

    def column_letter(index)
      letters = +""
      n = index
      loop do
        letters.prepend((65 + (n % 26)).chr)
        n = (n / 26) - 1
        break if n < 0
      end
      letters
    end

    def pad_row(row, size)
      values = Array(row).map(&:to_s)
      values.fill("", values.length...size)
      values.first(size)
    end

    def failure(message)
      Result.new(
        encoding: nil,
        delimiter: nil,
        has_header: nil,
        header_confidence: nil,
        needs_header_confirmation: false,
        warnings: [],
        headers: [],
        sample_rows: [],
        estimated_data_rows: 0,
        error: message
      )
    end
  end
end
