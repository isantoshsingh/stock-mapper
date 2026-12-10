# frozen_string_literal: true

require "test_helper"

class Imports::PurgeExpiredCsvJobTest < ActiveSupport::TestCase
  test "delegates to ExpiredCsvPurger" do
    Imports::ExpiredCsvPurger.any_instance.expects(:call).returns(2)
    Imports::PurgeExpiredCsvJob.perform_now
  end
end
