# frozen_string_literal: true

require "test_helper"

class SyncLogs::PurgeExpiredJobTest < ActiveSupport::TestCase
  test "delegates to ExpiredPurger" do
    SyncLogs::ExpiredPurger.any_instance.expects(:call).returns(1)
    SyncLogs::PurgeExpiredJob.perform_now
  end
end
