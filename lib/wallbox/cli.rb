require 'optparse'
require 'wallbox/backfill_command'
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
          wallbox:backfill                 Calculate the corrected fields for the past, writes only with --write

      Options:
    TEXT

    class UsageError < StandardError; end

    def initialize(config:)
      @config = config
    end

    # Returns the exit status
    def run(arguments)
      command, *rest = arguments
      case command
      when 'wallbox:curve' then curve(parse(rest))
      when 'wallbox:backfill' then backfill(parse(rest))
      else raise UsageError, "Unknown command: #{command}"
      end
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
      raise UsageError, '--write works only with wallbox:backfill' if options[:write]

      CurveCommand.new(history:, period: period(options), logger: config.logger).run
    end

    def backfill(options)
      raise UsageError, 'SENEC_WALLBOX_POWER_FACTORS is missing' unless config.wallbox_curve

      BackfillCommand.new(
        history:,
        period: period(options),
        curve: config.wallbox_curve,
        logger: config.logger,
        write: options[:write],
      ).run
    end

    def history = @history ||= History.new(config)
    def period(options) = Period.new(history:, **options.slice(:from, :to))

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
        parser.on('--write', 'Write to InfluxDB (only wallbox:backfill)')
      end
    end

    def date(string)
      Date.iso8601(string)
    rescue Date::Error
      raise UsageError, "Invalid date: #{string}"
    end
  end
end
