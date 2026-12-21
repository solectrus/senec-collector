# Estimates active power from apparent power. The curve is a list of points
# `apparent power in VA:power factor`, for example `5600:0.78,6000:0.89,12000:1`.
# Between two points the factor is interpolated, outside of them the nearest
# point counts.
class PowerFactorCurve
  FORMAT = /\A\d+:\d+(\.\d+)?(,\d+:\d+(\.\d+)?)*\z/
  private_constant :FORMAT

  def self.parse(string)
    raise ArgumentError, 'expected format is VA:FACTOR,VA:FACTOR' unless string.match?(FORMAT)

    new(string.split(',').map { |point| point.split(':').map(&:to_f) })
  end

  def initialize(points)
    apparent, factors = points.transpose
    raise ArgumentError, 'apparent power must increase' unless apparent.each_cons(2).all? { |a, b| a < b }
    raise ArgumentError, 'factors must be greater than 0, up to 1' unless factors.all? { it.positive? && it <= 1 }

    @points = points
  end

  def active_power(apparent_power)
    apparent_power * factor(apparent_power)
  end

  private

  attr_reader :points

  def factor(apparent_power)
    left = points.rfind { |apparent, _| apparent <= apparent_power } || points.first
    right = points.find { |apparent, _| apparent >= apparent_power } || points.last

    left == right ? left.last : interpolate(apparent_power, left, right)
  end

  def interpolate(apparent_power, left, right)
    share = (apparent_power - left.first) / (right.first - left.first)

    left.last + ((right.last - left.last) * share)
  end
end
