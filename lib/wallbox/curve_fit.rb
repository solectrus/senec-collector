require 'wallbox/stats'

module Wallbox
  # Finds the power factors of the wallbox from the charges of the past
  module CurveFit
    # Width of a group of nearly equal apparent powers
    STEP = 1.01

    # Below this apparent power in VA, a value says nothing about the car
    MIN_APPARENT = 500

    # Samples that a charge needs in a group
    MIN_SAMPLES = 4

    # Number of values for one point of the curve, and how far away they can be
    MIN_NEIGHBORS = 5
    MAX_NEIGHBORS = 30
    REACH = 1.03

    MIN_FACTOR = 0.05

    # Leave out a point if the line between its neighbors is that close
    TOLERANCE = 0.02

    module_function

    # One value [apparent power, power factor] for each group. Each charge has
    # the same weight, however long it is.
    def values(charge)
      steady(charge.charging).group_by { group(it.wallbox) }.values.select { it.size >= MIN_SAMPLES }.map do |samples|
        [
          Stats.median(samples.map(&:wallbox)),
          Stats.median(samples.map { charge.measured(it) / it.wallbox }),
        ]
      end
    end

    # Value for SENEC_WALLBOX_POWER_FACTORS, nil if there are too few values
    def call(values)
      points = rounded(simplify(smooth(values.sort)))
      points.map { it.join(':') }.join(',') if points.any?
    end

    def rounded(points)
      points = points.map { |apparent, factor| [apparent.round(-1), factor.round(2)] }.uniq(&:first)
      # Above the last point, the factor stays the same anyway
      points.pop while points.size > 1 && points[-1].last == points[-2].last
      points
    end

    def group(apparent) = (Math.log(apparent) / Math.log(STEP)).floor

    # The wallbox and the grid meter do not change at the same second, so only
    # samples with a constant power count
    def steady(samples)
      samples.each_cons(3).filter_map do |before, sample, after|
        next if sample.wallbox < MIN_APPARENT || sample.balance.nil?

        sample if [before, after].all? { (it.wallbox - sample.wallbox).abs <= sample.wallbox * (STEP - 1) }
      end
    end

    def smooth(values)
      return [] if values.empty?

      grid(values.first.first, values.last.first).filter_map { point(values, it) }.uniq(&:first).sort
    end

    def grid(first, last) = Enumerator.produce(first) { it * STEP }.take_while { it <= last }

    def point(values, apparent)
      near = values.select { |value, _| value.between?(apparent / REACH, apparent * REACH) }
                   .min_by(MAX_NEIGHBORS) { |value, _| (value - apparent).abs }
      return if near.size < MIN_NEIGHBORS

      factor = Stats.median(near.map(&:last))
      [Stats.median(near.map(&:first)), [factor, 1.0].min] if factor >= MIN_FACTOR
    end

    # Ramer-Douglas-Peucker algorithm
    def simplify(points)
      return points if points.size < 3

      distances = points.map { distance(it, points.first, points.last) }
      index = distances.index(distances.max)
      return points.values_at(0, -1) if distances[index] < TOLERANCE

      simplify(points[..index])[..-2] + simplify(points[index..])
    end

    def distance(point, first, last)
      share = (point.first - first.first) / (last.first - first.first)
      (point.last - first.last - ((last.last - first.last) * share)).abs
    end
  end
end
