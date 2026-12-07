# frozen_string_literal: true

require "test_helper"
require "stringio"

class Imports::DialectDetectorTest < ActiveSupport::TestCase
  test "detects clean utf-8 comma csv with headers" do
    result = detect("SKU,Price,Quantity\nABC,1,5\n")
    assert result.success?
    assert_equal "UTF-8", result.encoding
    assert_equal ",", result.delimiter
    assert_equal true, result.has_header
    assert_includes result.headers, "SKU"
    assert_includes result.headers, "Quantity"
  end

  test "detects utf-8 bom" do
    raw = "\xEF\xBB\xBFSKU,Quantity\nA,1\n".b
    result = detect_bytes(raw)
    assert result.success?
    assert_equal "UTF-8", result.encoding
    assert_equal true, result.has_header
  end

  test "detects semicolon delimiter" do
    result = detect("SKU;Quantity\nA;2\n")
    assert_equal ";", result.delimiter
  end

  test "ignores trailing blank lines when detecting semicolon delimiter" do
    result = detect("SKU;Qty\nA1;5\nB2;7\n\n\n")
    assert result.success?, result.error
    assert_equal ";", result.delimiter
    assert_equal [ "SKU", "Qty" ], result.headers
  end

  test "column labels continue past Column Z" do
    detector = Imports::DialectDetector.new(io: StringIO.new("1\n".b))
    labels = detector.send(:column_labels, 28)
    assert_equal "Column Z", labels[25]
    assert_equal "Column AA", labels[26]
    assert_equal "Column AB", labels[27]
  end



  test "detects tab delimiter" do
    result = detect("SKU\tQuantity\nA\t2\n")
    assert_equal "\t", result.delimiter
  end

  test "detects semicolon when the 64KiB sample ends inside a quoted newline" do
    csv = +"SKU;Note;Quantity\n"
    csv << "PAD;ok;1\n" while csv.bytesize + 48 < 64.kilobytes
    csv << "B;\""
    csv << ("a" * [ 64.kilobytes - csv.bytesize - 2, 1 ].max)
    csv << "\ninside-quote\";2\nC;ok;3\n"

    result = detect(csv)
    assert result.success?, result.error
    assert_equal ";", result.delimiter
    assert_equal [ "SKU", "Note", "Quantity" ], result.headers
  end

  test "windows-1252 assumed with warning" do
    raw = "SKU,Quantity\nCaf\xE9,1\n".b
    result = detect_bytes(raw)
    assert result.success?
    assert_equal "Windows-1252", result.encoding
    assert result.warnings.any? { |w| w.include?("Windows-1252") }
  end

  test "headerless numeric first row" do
    result = detect("00123,10\n00456,2\n")
    assert_equal false, result.has_header
    assert result.headers.first.start_with?("Column")
  end

  test "single column warns and defaults comma" do
    result = detect("onlycolumn\nvalue\n")
    assert result.success?
    assert result.warnings.any? { |w| w.include?("single column") || w.include?("delimiter") }
  end

  test "malformed quotes fail explicitly" do
    result = detect("SKU,Quantity\n\"broken,1\n")
    assert_not result.success?
    assert_match(/Malformed CSV/i, result.error)
  end

  test "messy header aliases suggest header present" do
    result = detect("Supplier Article No.,Available Qty,Wholesale Price\na,1,2\n")
    assert_equal true, result.has_header
  end

  test "corpus 14 keeps blank rows and trailing empty columns in samples" do
    csv = "SKU,Quantity,Note\nA,1,\n\nB,2,extra\n"
    result = detect(csv)
    assert result.success?
    assert_equal true, result.has_header
    assert_equal 3, result.estimated_data_rows
    assert result.sample_rows.any? { |row| row.all?(&:blank?) || row == [ "", "", "" ] || row[0].blank? }
    assert_equal [ "A", "1", "" ], result.sample_rows.first
  end

  test "rejects files over max data rows" do
    rows = [ "SKU,Quantity" ] + Array.new(5) { |i| "SKU#{i},#{i}" }
    result = Imports::DialectDetector.new(
      io: StringIO.new(rows.join("\n").b),
      max_data_rows: 3
    ).call

    assert_not result.success?
    assert_match(/maximum of 3 data rows/i, result.error)
  end

  test "rejects files over max bytes while reading" do
    result = Imports::DialectDetector.new(
      io: StringIO.new(("SKU,Quantity\nA,1\n" * 20).b),
      max_bytes: 32
    ).call

    assert_not result.success?
    assert_match(/maximum size/i, result.error)
  end

  test "does not define a silent 2MB analysis ceiling" do
    assert_not Imports::DialectDetector.const_defined?(:MAX_READ_BYTES)
  end

  test "counts every data row for full files within max bytes" do
    rows = [ "SKU,Quantity" ] + Array.new(120) { |i| "SKU#{i},#{i}" }
    result = detect(rows.join("\n"))
    assert result.success?, result.error
    assert_equal 120, result.estimated_data_rows
  end

  test "encoding and delimiter overrides are applied" do
    raw = "SKU;Quantity\nA;1\n".b
    result = Imports::DialectDetector.new(
      io: StringIO.new(raw),
      encoding_override: "UTF-8",
      delimiter_override: ";"
    ).call

    assert result.success?
    assert_equal "UTF-8", result.encoding
    assert_equal ";", result.delimiter
    assert result.warnings.any? { |w| w.include?("overridden") }
  end

  test "invalid encoding override is rejected" do
    result = Imports::DialectDetector.new(
      io: StringIO.new("SKU,Quantity\nA,1\n".b),
      encoding_override: "ISO-8859-1"
    ).call

    assert_not result.success?
    assert_match(/Unsupported encoding/i, result.error)
  end

  test "uncertain headers require confirmation" do
    result = detect("Colour,Warehouse Bin\nWIDGET,3\n")
    assert result.needs_header_confirmation
    assert_nil result.has_header
  end

  private

  def detect(text)
    detect_bytes(text.b)
  end

  def detect_bytes(bytes)
    Imports::DialectDetector.new(io: StringIO.new(bytes)).call
  end
end
