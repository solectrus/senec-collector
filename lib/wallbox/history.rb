require 'date'
require 'influxdb-client'
require 'json'
require 'openssl'
require 'socket'
require 'wallbox/sample'
require 'wallbox_correction'

module Wallbox
  # The data of the collector in InfluxDB. Writes only the corrected fields.
  class History
    class Error < StandardError; end

    POWER_FIELDS = %w[wallbox_charge_power house_power].freeze
    BALANCE_FIELDS = %w[inverter_power grid_power_plus grid_power_minus bat_power_plus bat_power_minus].freeze
    CORRECTED_FIELDS = %w[wallbox_charge_power_corrected house_power_corrected].freeze

    COLUMNS = %w[_time _field _value].freeze

    BATCH_SIZE = 5000
    MAX_ATTEMPTS = 5
    TIMEOUT = 120

    # Status codes for a token without access. InfluxDB also uses 404 for it.
    ACCESS_CODES = %w[401 403 404].freeze

    # Network errors that the client does not convert to an InfluxError, for
    # example an unknown host
    NETWORK_ERRORS = [SocketError, SystemCallError, OpenSSL::SSL::SSLError].freeze

    def initialize(config)
      @config = config
    end

    # Date of the first record, nil without data. One of the fields can be missing
    # because of SENEC_IGNORE.
    def first_date
      rows = query(<<~FLUX)
        #{source(0, Time.now.to_i)}
          |> filter(fn: (r) => #{any_field(POWER_FIELDS)})
          |> first()
      FLUX
      Time.at(rows.map(&:first).min / 1_000_000_000).to_date if rows.any?
    end

    # [[start, stop], ...] in seconds
    def charges(from, to)
      rows = query(<<~FLUX)
        #{source(from, to)}
          |> filter(fn: (r) => r._field == "wallbox_charge_power" and r._value > 0)
      FLUX
      times = rows.map { it.first / 1e9 }.sort
      times.slice_when { |a, b| b - a > MAX_GAP }.map { it.values_at(0, -1) }
    end

    # Samples from (inclusive) to (exclusive), in seconds. The balance needs
    # more fields, so it is optional.
    def samples(from, to, balance: true)
      fields = balance ? POWER_FIELDS + BALANCE_FIELDS : POWER_FIELDS
      records = Hash.new { |hash, time| hash[time] = {} }
      each_row(<<~FLUX) { |time, field, value| records[time][field] = value }
        #{source(from, to)}
          |> filter(fn: (r) => #{any_field(fields)})
      FLUX

      records.sort.filter_map { |time, values| sample(time, values) }
    end

    # points: [[time in ns, wallbox, house], ...], a value can be nil. Returns the
    # number of written points.
    def write(points)
      lines = points.filter_map { line(*it) }
      lines.each_slice(BATCH_SIZE) do |batch|
        with_retry do
          write_api.write(data: batch.join("\n"), bucket: @config.influx_bucket, org: @config.influx_org,
                          precision: InfluxDB2::WritePrecision::NANOSECOND,)
        end
      end
      lines.size
    end

    private

    # If the collector ignores the wallbox power, nobody knows if a car charges
    # in a sample without it, so the result is nil
    def sample(time, values)
      return if values['wallbox_charge_power'].nil? && @config.excludes?(:wallbox_charge_power)

      Sample.new(time:, wallbox: values['wallbox_charge_power'], house: values['house_power'], balance: balance(values))
    end

    # A missing field (for example because of SENEC_IGNORE) is not 0, so the
    # balance is unknown
    def balance(values)
      fields = values.slice(*BALANCE_FIELDS)
      WallboxCorrection.balance(**fields.transform_keys(&:to_sym)) if fields.size == BALANCE_FIELDS.size
    end

    # The collector writes integers. InfluxDB rejects a field with two types.
    # Like the collector, this leaves out the fields in SENEC_IGNORE.
    def line(time, *values)
      fields = CORRECTED_FIELDS.zip(values).filter_map do |field, value|
        "#{field}=#{value}i" if value && !@config.excludes?(field.to_sym)
      end
      "#{measurement} #{fields.join(',')} #{time}" if fields.any?
    end

    def measurement = @config.influx_measurement.gsub(/[, ]/) { "\\#{it}" }

    def source(from, to)
      <<~FLUX.chomp
        from(bucket: #{@config.influx_bucket.to_json})
          |> range(start: #{time(from)}, stop: #{time(to)})
          |> filter(fn: (r) => r._measurement == #{@config.influx_measurement.to_json})
      FLUX
    end

    def any_field(fields) = fields.map { %(r._field == "#{it}") }.join(' or ')

    def time(seconds) = Time.at(seconds).utc.iso8601(3)

    # [[time in ns, field, value], ...]
    def query(flux) = enum_for(:each_row, flux).to_a

    # Yields the time in ns, the field and the value. One day has more than
    # 100,000 rows, so they are not collected first.
    def each_row(flux)
      # The parser of the client is slow with millions of rows. The values are
      # numbers and names of fields, so the CSV has no quotes.
      columns = []
      csv(flux).each_line(chomp: true) do |line|
        cells = line.split(',')
        if cells.include?('_time')
          columns = COLUMNS.map { cells.index(it) }
          next
        end
        next if cells.empty?

        time, field, value = cells.values_at(*columns)
        yield nanoseconds(time), field, value.to_f.round
      end
    end

    def csv(flux)
      query = "#{flux}  |> keep(columns: #{COLUMNS.to_json})"
      body = with_retry { query_api.query_raw(query:, dialect: InfluxDB2::Dialect.new(header: true, annotations: [])) }

      # If a query fails after the response has begun, the status is still 200
      # and the error is a table in the body
      error = body[/^,?error,reference\r?\n,?(.*)/, 1]
      raise Error, "InfluxDB: #{error.strip}" if error

      body
    end

    # Time.new is much faster than Time.iso8601
    def nanoseconds(string) = Time.new(string).then { (it.to_i * 1_000_000_000) + it.nsec }

    def with_retry(&)
      attempt = 1
      begin
        convert_network_errors(&)
      rescue InfluxDB2::InfluxError => e
        raise Error, message(e) if attempt >= MAX_ATTEMPTS || !temporary?(e)

        Kernel.sleep(2**attempt)
        attempt += 1
        retry
      end
    end

    def convert_network_errors
      yield
    rescue *NETWORK_ERRORS => e
      raise InfluxDB2::InfluxError.from_error(e)
    end

    # A network error has no code
    def temporary?(error) = error.code.to_s.match?(/\A(|429|5\d\d)\z/)

    def message(error)
      text = "InfluxDB: #{[error.code, error.message].join(' ').strip}"
      return text unless ACCESS_CODES.include?(error.code.to_s)

      "#{text}\nMake sure that INFLUX_HOST is the InfluxDB itself and that INFLUX_TOKEN has the necessary access."
    end

    def client
      @client ||= InfluxDB2::Client.new(
        @config.influx_url,
        @config.influx_token,
        org: @config.influx_org,
        use_ssl: @config.influx_schema == :https,
        read_timeout: TIMEOUT,
      )
    end

    def query_api = @query_api ||= client.create_query_api
    def write_api = @write_api ||= client.create_write_api
  end
end
