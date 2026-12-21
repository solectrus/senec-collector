require 'solectrus_record'
require 'wallbox_correction'
require 'forwardable'

class LocalAdapter
  extend Forwardable

  GRID_FIELDS = %i[
    grid_voltage_l1
    grid_voltage_l2
    grid_voltage_l3
    grid_frequency
  ].freeze

  # The basic request plus voltage and frequency of the grid meter. Unlike
  # Senec::Local::GRID_METER_REQUEST, it does not ask for the current (I_AC),
  # because the collector does not write it.
  GRID_VOLTAGE_REQUEST = Senec::Local::BASIC_REQUEST.merge(PM1OBJ1: { FREQ: '', U_AC: '' }).freeze

  def_delegators :config, :logger

  def initialize(config:)
    @config = config

    logger.info "Pulling from your local SENEC at #{config.senec_url} every #{config.senec_interval} seconds"
    logger.info 'Correcting wallbox and house power (SENEC_WALLBOX_POWER_FACTORS)' if config.wallbox_curve
  end

  attr_reader :config

  def connection
    @connection ||=
      Senec::Local::Connection.new(host: config.senec_host, schema: config.senec_schema)
  end

  def state_names
    @state_names ||= fetch_state_names
  end

  def solectrus_record(id = 1)
    # Reset data cache
    @data = nil

    SolectrusRecord.new(id, record_hash).tap do |record|
      logger.info success_message(record)
    end
  rescue StandardError => e
    logger.error failure_message(e)
    nil
  end

  private

  # Maximum delay (seconds) between retries. Backoff caps here.
  MAX_RETRY_DELAY = 60

  # Maximum number of retry attempts; nil means unlimited.
  # Tests override this via stub_const to avoid blocking on missing fixtures.
  MAX_RETRIES = nil

  private_constant :MAX_RETRY_DELAY, :MAX_RETRIES

  def fetch_state_names
    attempt = 0

    begin
      attempt += 1
      names = request_state_names
      return fallback_state_names if names.nil? || names.empty?

      logger.info "OK, got #{names.length} state names"
      names
    rescue StandardError => e
      max = self.class.const_get(:MAX_RETRIES)
      raise if max && attempt > max

      delay = retry_delay(attempt)
      logger.error "Failed (attempt #{attempt}): #{e}. Retrying in #{delay}s..."
      sleep delay
      retry
    end
  end

  def request_state_names
    logger.info "Getting state names (language: #{config.senec_language}) from SENEC by parsing source code..."

    Senec::Local::State.new(connection:).names(language: config.senec_language)
  end

  # If the request itself succeeded but no state names could be parsed,
  # retrying would not help (SENEC must have changed the JS format).
  # Fall back to numeric codes so InfluxDB at least gets measurements.
  def fallback_state_names
    logger.error 'No state names found in source code - falling back to numeric codes'
    Hash.new { |_, key| key.to_s }
  end

  def retry_delay(attempt)
    [2**[attempt - 1, 5].min, MAX_RETRY_DELAY].min
  end

  def record_hash
    raw_record_hash.except(*config.senec_ignore)
  end

  def raw_record_hash # rubocop:disable Metrics/MethodLength,Metrics/AbcSize
    {
      measure_time:,
      case_temp:,
      inverter_power:,
      mpp1_power:,
      mpp2_power:,
      mpp3_power:,
      power_ratio:,
      house_power:,
      bat_power_plus:,
      bat_power_minus:,
      bat_fuel_charge:,
      bat_charge_current:,
      bat_voltage:,
      ev_connected:,
      wallbox_charge_power:,
      wallbox_charge_power0: wallbox_charge_power(0),
      wallbox_charge_power1: wallbox_charge_power(1),
      wallbox_charge_power2: wallbox_charge_power(2),
      wallbox_charge_power3: wallbox_charge_power(3),
      grid_power_plus:,
      grid_power_minus:,
      current_state:,
      current_state_code:,
      current_state_ok:,
      application_version:,
      response_duration:,
      **grid_fields,
      **corrected_fields,
    }
  end

  def data
    @data ||= Senec::Local::Request.new(connection:, state_names:, body: request_body)
  end

  def request_body
    grid_meter? ? GRID_VOLTAGE_REQUEST : Senec::Local::BASIC_REQUEST
  end

  # The grid meter adds 2 variables to each request. If all its fields are
  # ignored, the request does not ask for it.
  def grid_meter?
    !GRID_FIELDS.all? { config.excludes?(it) }
  end

  # A device without a readable grid meter (for example older firmware)
  # still delivers all other fields
  def grid_fields
    return {} unless grid_meter?

    read_grid_fields.tap { @grid_error_logged = false }
  rescue Senec::Local::Error => e
    # Log once per failure series only, because this runs every few seconds
    logger.error "Grid meter not readable: #{e.message}" unless @grid_error_logged
    @grid_error_logged = true
    {}
  end

  def read_grid_fields
    voltages = data.grid_voltage

    {
      grid_voltage_l1: voltages[0],
      grid_voltage_l2: voltages[1],
      grid_voltage_l3: voltages[2],
      grid_frequency: data.grid_frequency,
    }.compact
  end

  # Two more fields, the original ones do not change
  def corrected_fields
    return {} unless config.wallbox_curve

    wallbox, house = WallboxCorrection.new(config.wallbox_curve)
                                      .call(wallbox: wallbox_charge_power, house: house_power, balance: power_balance)

    { wallbox_charge_power_corrected: wallbox, house_power_corrected: house }
  end

  # Total consumption of house and wallbox
  def power_balance
    WallboxCorrection.balance(inverter_power:, grid_power_plus:, grid_power_minus:, bat_power_plus:, bat_power_minus:)
  end

  def success_message(record)
    [
      "\nGot record ##{record.id} at " \
      "#{Time.at(record.measure_time).localtime} " \
      "within #{record.response_duration} ms",
      record.current_state,
      ("Inverter #{record.inverter_power} W" unless config.excludes?(:inverter_power)),
      ("House #{record.house_power} W" unless config.excludes?(:house_power)),
      ("Wallbox #{record.wallbox_charge_power} W" unless config.excludes?(:wallbox_charge_power)),
    ].compact.join(', ')
  end

  def failure_message(error)
    "Error getting data from SENEC at #{config.senec_url}: #{error}"
  end

  def response_duration
    (data.response_duration * 1000).round
  end

  def measure_time
    data.measure_time
  end

  def current_state_code
    data.current_state_code
  end

  def current_state
    data.current_state_name
  end

  OK_STATES = [
    13, # BATTERY FULL
    14, # CHARGE
    15, # BATTERY EMPTY
    16, # DISCHARGE
    17, # PV + DISCHARGE
    18, # GRID + DISCHARGE
    21, # OWN CONSUMPTION
    54, # ABSORPTION PHASE
    56, # PEAK-SHAVING: WAIT
    88, # DISCHARGE PROHIBITED
    89, # SPARE CAPACITY
  ].freeze
  private_constant :OK_STATES

  def current_state_ok # rubocop:disable Naming/PredicateMethod
    OK_STATES.include? current_state_code
  end

  def case_temp
    data.case_temp
  end

  def application_version
    data.application_version
  end

  def inverter_power
    data.inverter_power.round
  end

  def mpp1_power
    data.mpp_power[0]&.round
  end

  def mpp2_power
    data.mpp_power[1]&.round
  end

  def mpp3_power
    data.mpp_power[2]&.round
  end

  def power_ratio
    data.power_ratio
  end

  def house_power
    data.house_power.round
  end

  def bat_power_plus
    data.bat_power.positive? ? data.bat_power.round : 0
  end

  def bat_power_minus
    data.bat_power.negative? ? -data.bat_power.round : 0
  end

  def bat_fuel_charge
    data.bat_fuel_charge
  end

  def bat_charge_current
    data.bat_charge_current
  end

  def bat_voltage
    data.bat_voltage
  end

  def ev_connected # rubocop:disable Naming/PredicateMethod
    data.ev_connected.any?(&:positive?)
  end

  def wallbox_charge_power(index = nil)
    if index
      data.wallbox_charge_power[index].round
    else
      data.wallbox_charge_power.sum.round
    end
  end

  def grid_power_plus
    data.grid_power.positive? ? data.grid_power.round : 0
  end

  def grid_power_minus
    data.grid_power.negative? ? -data.grid_power.round : 0
  end
end
