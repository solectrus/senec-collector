require 'wallbox/sample'

# Stands in for Wallbox::History. Each sample is 5 seconds after the last one.
class FakeHistory
  START = Time.new(2024, 1, 10, 12).to_i

  # values: [[wallbox, house, balance], ...]
  def self.samples(values, start: START)
    values.each_with_index.map do |(wallbox, house, balance), index|
      Wallbox::Sample.new(time: (start + (index * 5)) * 1_000_000_000, wallbox:, house:, balance:)
    end
  end

  def initialize(samples)
    @all = samples
    @written = []
  end

  attr_reader :written

  def first_date = @all.any? ? Time.at(@all.first.seconds).to_date : nil

  def samples(from, to, balance: true)
    samples = @all.select { it.seconds >= from && it.seconds < to }
    balance ? samples : samples.map { it.with(balance: nil) }
  end

  def charges(from, to)
    samples(from, to).select(&:charging?).map(&:seconds)
                     .slice_when { |a, b| b - a > Wallbox::MAX_GAP }.map { it.values_at(0, -1) }
  end

  def write(points)
    points = points.reject { |_, *values| values.none? }
    @written.concat(points)
    points.size
  end
end
