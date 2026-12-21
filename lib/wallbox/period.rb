require 'date'

module Wallbox
  # The days to process, by default all days with data
  class Period
    class NoData < StandardError; end

    def initialize(history:, from: nil, to: nil)
      @from = from || history.first_date || raise(NoData, 'No data found')
      @to = to || Date.today
      raise NoData, "No data between #{@from} and #{@to}" if @from > @to
    end

    attr_reader :from, :to

    # Lists of days
    def months = (from..to).slice_when { |a, b| a.month != b.month }

    def to_s = "#{from} to #{to}"

    # Seconds of the begin of a day
    def self.start_of(day) = day.to_time.to_i

    # Limits in seconds to find the charges of these days. A charge can begin
    # before the days and end after them.
    def self.around(days) = [start_of(days.first - 1), start_of(days.last + 2)]
  end
end
