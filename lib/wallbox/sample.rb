module Wallbox
  # Seconds without a charging power that end a charge. Imported data can have
  # one value per 5 minutes.
  MAX_GAP = 330

  # [[sample, factor to get kWh from W], ...] for the samples with a charging
  # power. A pause ends the energy of the sample before it. Old data can have
  # samples without a wallbox power in between.
  def self.charging_intervals(samples)
    samples.reject { it.wallbox.nil? }.each_cons(2).filter_map do |sample, following|
      [sample, sample.kilo_hours_until(following)] if sample.charging?
    end
  end

  # One record of the collector. `time` in ns, all other values in W, nil if
  # missing. `balance` is the total consumption of house and wallbox.
  Sample =
    Data.define(:time, :wallbox, :house, :balance) do
      def seconds = time / 1e9

      # Factor to get kWh from W, until the next sample. A long gap does not count.
      def kilo_hours_until(following) = [following.seconds - seconds, MAX_GAP].min / 3_600_000.0

      def charging? = wallbox.to_i.positive?

      def idle? = wallbox&.zero? && !balance.nil?

      # An old firmware limited the wallbox power to the balance, so nothing was
      # left for the house
      def limited?
        charging? && house&.zero? && !balance.nil? && (wallbox - balance).abs <= 5
      end
    end
end
