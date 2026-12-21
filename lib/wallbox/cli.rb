require 'optparse'
require 'wallbox/curve_command'
require 'wallbox/history'
require 'wallbox/period'

module Wallbox
  # Commands for the data of the past. They use only InfluxDB and never send a
  # request to the SENEC device.
  class Cli
    BANNER = <<~TEXT.freeze
      Commands:
          wallbox:curve                    Suggest a value for SENEC_WALLBOX_POWER_FACTORS, writes nothing

      Options:
    TEXT

    class UsageError < StandardError; end

    def initialize(config:)
      @config = config
    end

    # Returns the exit status
    def run(arguments)
      command, *rest = arguments
      raise UsageError, "Unknown command: #{command}" unless command == 'wallbox:curve'

      curve(parse(rest))
      0
    rescue UsageError, OptionParser::ParseError => e
      fail_with("#{e.message}\n\n#{parser.help}")
    rescue History::Error, Period::NoData => e
      fail_with(e.message)
    end

    private

    attr_reader :config

    def fail_with(message)
      config.logger.error(message)
      1
    end

    def curve(options)
      CurveCommand.new(history:, period: period(options), logger: config.logger).run
    end

    def history = @history ||= History.new(config)
    def period(options) = Period.new(history:, **options)

    def parse(arguments)
      options = {}
      rest = parser.parse(arguments, into: options)
      raise UsageError, "Unknown argument: #{rest.first}" if rest.any?

      options
    end

    def parser
      OptionParser.new(BANNER) do |parser|
        parser.on('--from DATE', 'First day, for example 2024-01-31 (default: first day with data)') { date(it) }
        parser.on('--to DATE', 'Last day (default: today)') { date(it) }
      end
    end

    def date(string)
      Date.iso8601(string)
    rescue Date::Error
      raise UsageError, "Invalid date: #{string}"
    end
  end
end
