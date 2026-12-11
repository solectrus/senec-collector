require 'flux_writer'
require 'forwardable'

class InfluxPush
  extend Forwardable

  # Maximum number of records to push in one request
  BATCH_SIZE = 1000

  # HTTP status codes for data that InfluxDB will never accept (e.g. field type conflict).
  # Retrying such records would block all other records.
  REJECTED_CODES = %w[400 422].freeze

  def_delegators :config, :logger

  def initialize(config:, queue:)
    @config = config
    @queue = queue
    @flux_writer = FluxWriter.new(config)
    @pending = []
  end

  attr_reader :config, :queue, :flux_writer

  def ready?
    flux_writer.ready?
  end

  # Avoid logging the first failed push if InfluxDB is already known to be unavailable
  def mark_unavailable
    @failing_since = Time.now
  end

  # Records taken from the queue, but not pushed yet. A record is either
  # in the queue or pending, never in both. The pending records are lost if
  # the thread is killed, so the caller must save them.
  def pending_records
    @pending
  end

  def run
    until queue.closed?
      # Defer Thread#exit until the next blocking call (waiting for the queue),
      # so records taken from the queue are always tracked as pending.
      # Records that failed are pushed again before any newer ones.
      Thread.handle_interrupt(Object => :on_blocking) { @pending = next_batch } if @pending.empty?

      # Push (unless queue has been closed)
      @pending = push(@pending) if @pending.any?
    end
  end

  private

  def next_batch
    # Wait for a record to be added to the queue (nil if the queue has been closed)
    record = queue.pop
    return [] unless record

    # Add more records if available (e.g. buffered during an outage)
    records = [record]
    while records.size < BATCH_SIZE && (record = queue.pop(timeout: 0))
      records << record
    end
    records
  end

  # Returns the records that must be pushed again
  def push(records)
    write(records)
    []
  rescue StandardError => e
    if rejected_by_influx?(e)
      drop_rejected(records, e)
    else
      retry_later(records, e)
    end
  end

  def write(records)
    flux_writer.push(records)
    logger.info "Successfully pushed #{description(records)} to InfluxDB"
    log_recovery if @failing_since
  end

  def rejected_by_influx?(error)
    error.is_a?(InfluxDB2::InfluxError) && REJECTED_CODES.include?(error.code.to_s)
  end

  # Push the records one by one to drop the rejected ones only. Any other
  # error keeps the remaining records for one retry, so an outage does not
  # cost a timeout and a retry delay for each record.
  def drop_rejected(records, error)
    if records.one?
      drop(records.first, error)
    else
      records.each_with_index do |record, index|
        write([record])
      rescue StandardError => e
        return retry_later(records.drop(index), e) unless rejected_by_influx?(e)

        drop(record, e)
      end
    end
    []
  end

  def drop(record, error)
    logger.error "InfluxDB rejected record ##{record.id}, dropping it: #{error.message}"
  end

  # Keep the records and wait a bit before trying again
  def retry_later(records, error)
    report_outage(records, error)
    sleep(5)
    records
  end

  def description(records)
    records.one? ? "record ##{records.first.id}" : "#{records.size} records"
  end

  # Log the details of the first failure only. Every retry after it adds a single line,
  # so a glance at the end of the log shows that collecting goes on while InfluxDB is unreachable.
  def report_outage(records, error)
    if @failing_since
      # The pending records are not in the queue
      logger.error "InfluxDB unreachable for #{outage_duration} (#{error.message}) - " \
                   "#{queue.size + records.size} records buffered, collecting continues"
    else
      @failing_since = Time.now
      logger.error "Error while pushing #{description(records)} to InfluxDB: #{error.message}"
      logger.error 'Records will be buffered and pushed when InfluxDB is available again.'
    end
  end

  def log_recovery
    logger.info "InfluxDB is available again after #{outage_duration}, " \
                "#{queue.size} buffered records remaining"
    @failing_since = nil
  end

  # An outage can take seconds or days, so the unit follows its length
  def outage_duration
    seconds = (Time.now - @failing_since).round
    return "#{seconds}s" if seconds < 60

    minutes, seconds = seconds.divmod(60)
    return "#{minutes}m #{seconds}s" if minutes < 60

    hours, minutes = minutes.divmod(60)
    "#{hours}h #{minutes}m"
  end
end
