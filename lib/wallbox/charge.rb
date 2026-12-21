require 'wallbox/stats'

module Wallbox
  # One charge of a car, with the samples before and after it
  class Charge
    # Seconds before and after the charge to look for the load of the house
    MARGIN = 1800

    # Number of samples to calculate the load of the house from
    BASE_SAMPLES = 30

    def self.load(history, start, stop)
      new(start:, stop:, samples: history.samples(start - MARGIN, stop + MARGIN))
    end

    # The start and the stop are in seconds, the samples sorted by time
    def initialize(start:, stop:, samples:)
      @start = start
      @stop = stop
      @samples = samples
    end

    attr_reader :start, :stop

    # Samples of this charge, including short pauses. The margin can contain
    # samples of another charge.
    def samples = @samples.select { it.seconds.between?(start, stop) }

    def charging = @charging ||= samples.select(&:charging?)

    # In data of a newer firmware, a value is equal to the balance only by chance
    def legacy?
      return @legacy if defined?(@legacy)

      limited = charging.count(&:limited?)
      @legacy = limited >= 3 && limited > charging.count { it.house&.zero? } / 2.0
    end

    def base? = !(base_before.nil? || base_after.nil?)

    # Load of the house without the wallbox, interpolated between before and
    # after the charge. nil if unknown.
    def base_at(seconds)
      return base_before || base_after unless base?

      share = (seconds - start) / [stop - start, 1].max
      base_before + ((base_after - base_before) * share.clamp(0, 1))
    end

    # Active power of the wallbox from the balance, without a curve. nil if the
    # load of the house is unknown.
    def measured(sample)
      base = base_at(sample.seconds)
      [sample.balance - base, 0].max if base
    end

    private

    def base_before
      return @base_before if defined?(@base_before)

      @base_before = base(@samples.select { it.idle? && it.seconds < start }.last(BASE_SAMPLES))
    end

    def base_after
      return @base_after if defined?(@base_after)

      @base_after = base(@samples.select { it.idle? && it.seconds > stop }.first(BASE_SAMPLES))
    end

    def base(samples)
      Stats.median(samples.map(&:balance)) if samples.any?
    end
  end
end
