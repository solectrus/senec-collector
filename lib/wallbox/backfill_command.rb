require 'wallbox/energy_report'
require 'wallbox/past_correction'
require 'wallbox/period'

module Wallbox
  # Calculates the corrected fields for the past. Never changes the original
  # fields.
  class BackfillCommand
    def initialize(history:, period:, curve:, logger:, write: false)
      @history = history
      @period = period
      @curve = curve
      @logger = logger
      @write = write
      @report = EnergyReport.new
      @written = 0
    end

    def run
      logger.info "#{@write ? 'Writing the corrected fields' : 'Dry run'}, #{@period}"
      @period.months.each { process_month(it) }
      logger.info "\n#{@report}"
      logger.info "\n#{@write ? "#{@written} samples written" : 'Nothing was written. To write, add --write'}"
    end

    private

    attr_reader :logger

    def process_month(days)
      logger.info days.first.strftime('%Y-%m '), newline: false
      charges = @history.charges(*Period.around(days))
      correction = PastCorrection.new(history: @history, curve: @curve, charges:)

      days.each { process_day(it, charges, correction) }
      logger.info ''
    end

    def process_day(day, charges, correction)
      range = Period.start_of(day)...Period.start_of(day + 1)
      charging = charges.any? { |start, stop| start < range.end && stop >= range.begin }
      # Without a charge there is only something to copy
      return unless charging || @write

      samples = @history.samples(range.begin, range.end, balance: charging)
      process(samples, correction)
      logger.info '.', newline: false
    rescue StandardError, SignalException
      logger.error "\nStopped at #{day}. To continue, add --from #{day}"
      raise
    end

    def process(samples, correction)
      pairs = samples.map { [it, correction.call(it)] }
      @written += @history.write(pairs.map { |sample, result| [sample.time, result.wallbox, result.house] }) if @write
      @report.add(pairs)
    end
  end
end
