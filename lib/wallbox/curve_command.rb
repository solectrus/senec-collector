require 'power_factor_curve'
require 'wallbox/charge'
require 'wallbox/charge_energy'
require 'wallbox/curve_fit'
require 'wallbox/period'

module Wallbox
  # Suggests a value for SENEC_WALLBOX_POWER_FACTORS. Only reads.
  class CurveCommand
    # With fewer charges, the curve is a rough estimate
    ENOUGH_CHARGES = 100

    # In kWh. A smaller charge says nothing about the accuracy.
    MIN_ENERGY = 1

    def initialize(history:, period:, logger:)
      @history = history
      @period = period
      @logger = logger
      @energies = []
      @values = []
      @limited = 0
      @unknown = 0
    end

    def run
      logger.info "Reading the charges, #{@period}"
      @period.months.each { read_month(it) }
      logger.info "\n#{@energies.size} charges are usable. Not usable: #{@limited} with a power that an old firmware " \
                  "limited, #{@unknown} without a known load of the house."

      factors = CurveFit.call(@values)
      return logger.error('There are too few charges for a curve') unless factors

      report(factors)
    end

    private

    attr_reader :logger

    def read_month(days)
      logger.info days.first.strftime('%Y-%m '), newline: false
      charges_of(days).each { |start, stop| read_charge(start, stop) }
      logger.info ''
    end

    # A charge belongs to the month of its start, but it can end later
    def charges_of(days)
      month = Period.start_of(days.first)...Period.start_of(days.last + 1)

      @history.charges(*Period.around(days)).select { |start, _| month.cover?(start) }
    end

    def read_charge(start, stop)
      charge = Charge.load(@history, start, stop)
      logger.info '.', newline: false

      return @limited += 1 if charge.legacy?
      return @unknown += 1 unless charge.base?

      # Keep only the results, because all samples need too much memory
      @values.concat(CurveFit.values(charge))
      @energies << ChargeEnergy.new(charge)
    end

    def report(factors)
      curve = PowerFactorCurve.parse(factors)

      logger.info "\nSuggested curve:\n\nSENEC_WALLBOX_POWER_FACTORS=#{factors}\n\n"
      logger.info 'Energy of the usable charges in kWh. "Measured" comes from the power balance of the house.'
      logger.info 'Year | Charges | From SENEC |   Measured | With curve'
      @energies.group_by(&:year).sort.each { |year, energies| logger.info line(year, energies, curve) }
      logger.info line('all', @energies, curve)
      report_accuracy(curve)
    end

    def line(label, energies, curve)
      sums = [energies.sum(&:apparent), energies.sum(&:measured), energies.sum { it.corrected(curve) }]

      [label.to_s.ljust(4), energies.size.to_s.rjust(7), *sums.map { it.round.to_s.rjust(10) }].join(' | ')
    end

    def report_accuracy(curve)
      deviations = @energies.select { it.measured >= MIN_ENERGY }.map { it.deviation(curve) }
      if deviations.any?
        logger.info "\nDeviation per charge: The median is #{Stats.median(deviations).round(1)} %. " \
                    "90 % of the charges are below #{Stats.quantile(deviations, 0.9).round(1)} %." \
                    "\nThis includes changes of the house load during the charge."
      end
      return if @energies.size >= ENOUGH_CHARGES

      logger.info "\nThe curve is a rough estimate, because it comes from only #{@energies.size} charges."
    end
  end
end
