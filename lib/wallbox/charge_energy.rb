require 'wallbox/sample'

module Wallbox
  # Energy of one charge in kWh. `apparent_powers` has the energy from SENEC for
  # each apparent power, `measured` comes from the power balance of the house.
  class ChargeEnergy
    def initialize(charge)
      @year = Time.at(charge.start).year
      @apparent_powers = Hash.new(0)
      @measured = 0

      Wallbox.charging_intervals(charge.samples).each do |sample, factor|
        add(sample.wallbox, charge.measured(sample), factor) if sample.balance
      end
    end

    attr_reader :year, :measured

    def apparent = @apparent_powers.values.sum

    def corrected(curve) = @apparent_powers.sum { |power, energy| energy * curve.active_power(power) / power }

    # In percent
    def deviation(curve) = ((corrected(curve) / measured) - 1).abs * 100

    private

    def add(apparent, measured, factor)
      @apparent_powers[apparent] += apparent * factor
      @measured += measured * factor
    end
  end
end
