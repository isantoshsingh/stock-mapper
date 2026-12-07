class ApplicationJob < ActiveJob::Base
  # Defer enqueues until after the surrounding DB transaction commits so workers
  # never observe uncommitted import/shop rows (Solid Queue uses a separate DB).
  self.enqueue_after_transaction_commit = true

  # Automatically retry jobs that encountered a deadlock
  # retry_on ActiveRecord::Deadlocked

  # Most jobs are safe to ignore if the underlying records are no longer available
  # discard_on ActiveJob::DeserializationError
end
