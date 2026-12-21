require 'wallbox/charge'
require 'wallbox_correction'

module Wallbox
  # Corrects samples of the past with the formula of the collector. Only values
  # that an old firmware limited need another way.
  class PastCorrection
    # The note is nil, :limited or :incomplete
    Result = Data.define(:wallbox, :house, :note)

    # Without values, nothing is written. The collector can have written correct
    # values for the sample, and a gap is better than a wrong value.
    INCOMPLETE = Result.new(wallbox: nil, house: nil, note: :incomplete)

    # charges: [[start, stop], ...] in seconds
    def initialize(history:, curve:, charges:)
      @history = history
      @curve = curve
      @charges = charges
      @correction = WallboxCorrection.new(curve)
      @cache = {}
    end

    def call(sample)
      return INCOMPLETE if incomplete?(sample)
      return Result.new(wallbox: nil, house: sample.house, note: nil) if sample.wallbox.nil?

      measured = measured_if_limited(sample)
      return limited(sample, measured) if measured

      wallbox, house = @correction.call(wallbox: sample.wallbox, house: sample.house, balance: sample.balance)
      Result.new(wallbox:, house:, note: nil)
    end

    private

    # The correction needs the balance. Without a wallbox power during a charge,
    # the house power is too low, but nobody knows by how much.
    def incomplete?(sample)
      return times_at(sample.seconds) if sample.wallbox.nil?

      sample.charging? && sample.balance.nil?
    end

    # The apparent power is unknown, but not lower than the limited value. So
    # the active power comes from the balance, within the possible range.
    def limited(sample, measured)
      lowest = @curve.active_power(sample.wallbox).round
      wallbox = measured.round.clamp(lowest, sample.wallbox)

      Result.new(wallbox:, house: [sample.balance - wallbox, 0].max, note: :limited)
    end

    def measured_if_limited(sample)
      return unless sample.limited?

      charge = charge_at(sample.seconds)
      charge.measured(sample) if charge&.legacy?
    end

    def times_at(seconds) = @charges.find { |start, stop| seconds.between?(start, stop) }

    def charge_at(seconds)
      start, stop = times_at(seconds)
      return unless start

      @cache[start] ||= Charge.load(@history, start, stop)
    end
  end
end
