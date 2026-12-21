require 'wallbox/sample'

module Wallbox
  # Adds up the energy during the charges, per year
  class EnergyReport
    HEADER = <<~TEXT.freeze
           |      Wallbox while charging, kWh |        House while charging, kWh | Samples while charging
      Year |   original  corrected  difference |   original  corrected  difference |  limited  incomplete
    TEXT

    def initialize
      @years = Hash.new { |hash, year| hash[year] = Hash.new(0) }
    end

    # pairs: [[Sample, PastCorrection::Result], ...]
    def add(pairs)
      pairs.each { |sample, result| year(sample)[result.note] += 1 if result.note }

      results = pairs.to_h
      Wallbox.charging_intervals(results.keys).each do |sample, factor|
        # An incomplete result has no values
        add_energy(sample, results[sample], factor) if results[sample].wallbox
      end
    end

    def to_s
      lines = @years.sort.map { |year, sums| line(year, sums) }
      [HEADER.chomp, *lines, line('all', total)].join("\n")
    end

    private

    def year(sample) = @years[Time.at(sample.seconds).year]

    def add_energy(sample, result, factor)
      sums = year(sample)
      sums[:wallbox] += sample.wallbox * factor
      sums[:wallbox_corrected] += result.wallbox * factor
      sums[:house] += sample.house.to_i * factor
      sums[:house_corrected] += result.house.to_i * factor
    end

    def total = @years.values.reduce(Hash.new(0)) { |sum, year| sum.merge(year) { |_, a, b| a + b } }

    def line(label, sums)
      [
        label.to_s.ljust(4),
        energy(sums, :wallbox, :wallbox_corrected),
        energy(sums, :house, :house_corrected),
        "#{sums[:limited].to_s.rjust(8)} #{sums[:incomplete].to_s.rjust(11)}",
      ].join(' | ')
    end

    def energy(sums, original, corrected)
      difference = (sums[corrected] - sums[original]).round
      sign = '+' if difference.positive?

      "#{sums[original].round.to_s.rjust(10)} #{sums[corrected].round.to_s.rjust(10)} #{"#{sign}#{difference}".rjust(11)}"
    end
  end
end
