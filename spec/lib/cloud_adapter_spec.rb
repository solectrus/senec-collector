require 'cloud_adapter'
require 'config'

describe CloudAdapter do
  subject(:adapter) { described_class.new(config:) }

  let(:config) do
    Config.from_env(
      senec_adapter: :cloud,
      senec_interval: 60,
      senec_system_id:,
      senec_request_mode:,
    )
  end

  let(:senec_system_id) { nil }
  let(:senec_request_mode) { :minimal }

  let(:mock_systems) do
    [
      {
        'id' => 999_999,
        'controlUnitNumber' => '999999',
        'caseNumber' => '123456',
        'wallboxIds' => [],
      },
    ]
  end

  let(:mock_dashboard) do
    {
      'systemId' => 999_999,
      'currently' => {
        'powerGenerationInW' => 4200.0,
        'powerConsumptionInW' => 4300.0,
        'gridFeedInInW' => 1600.0,
        'gridDrawInW' => 100.0,
        'batteryChargeInW' => 0.0,
        'batteryDischargeInW' => 800.0,
        'batteryLevelInPercent' => 75.3,
        'selfSufficiencyInPercent' => 100.0,
      },
      'timestamp' => '2025-07-25T16:03:08Z',
      'electricVehicleConnected' => true,
    }
  end

  let(:mock_system_details) { {} }
  let(:mock_wallbox) { {} }

  let(:mock_connection) do
    instance_double(
      Senec::Cloud::Connection,
      systems: mock_systems,
      dashboard: mock_dashboard,
      system_details: mock_system_details,
      wallbox: mock_wallbox,
    )
  end

  before do
    config.logger = MemoryLogger.new

    allow(Senec::Cloud::Connection).to receive(:new).and_return(mock_connection)
  end

  describe '#initialize' do
    before { adapter }

    it do
      expect(config.logger.info_messages).to include(
        'Pulling from SENEC cloud every 60 seconds',
      )
    end
  end

  describe '#connection' do
    subject { adapter.connection }

    it { is_expected.to be(mock_connection) }
  end

  describe '#solectrus_record' do
    subject(:solectrus_record) { adapter.solectrus_record }

    it { is_expected.to be_a(SolectrusRecord) }

    it 'has an automatic id' do
      expect(solectrus_record.id).to eq(1)
    end

    it 'gets measure_time' do
      expect(solectrus_record.measure_time).to eq(1_753_459_388)
    end

    it 'gets inverter_power' do
      expect(solectrus_record.inverter_power).to eq(4200)
    end

    it 'gets grid_power_minus' do
      expect(solectrus_record.grid_power_minus).to eq(1600)
    end

    it 'gets grid_power_plus' do
      expect(solectrus_record.grid_power_plus).to eq(100)
    end

    it 'gets bat_power_minus' do
      expect(solectrus_record.bat_power_minus).to eq(800)
    end

    it 'gets bat_power_plus' do
      expect(solectrus_record.bat_power_plus).to eq(0)
    end

    it 'gets bat_fuel_charge' do
      expect(solectrus_record.bat_fuel_charge).to eq(75.3)
    end

    it 'gets ev_connected' do
      expect(solectrus_record.ev_connected).to be(true)
    end

    context 'with senec_system_id' do
      let(:senec_system_id) { '888888' }
      let(:mock_systems) do
        [999_999, 888_888].map { |id| { 'id' => id, 'controlUnitNumber' => id.to_s, 'caseNumber' => '123456' } }
      end

      it 'uses the given system instead of the first one' do
        solectrus_record

        expect(mock_connection).to have_received(:dashboard).with(888_888)
        expect(config.logger.info_messages).to include('Using SENEC_SYSTEM_ID 888888')
      end
    end

    context 'when senec_request_mode is :minimal (default)' do
      it 'gets current_state' do
        expect(solectrus_record.current_state).to be_nil
      end

      it 'gets current_state_ok' do
        expect(solectrus_record.current_state_ok).to be_nil
      end

      it 'gets case_temp' do
        expect(solectrus_record.case_temp).to be_nil
      end

      it 'gets application_version' do
        expect(solectrus_record.application_version).to be_nil
      end
    end

    context 'when senec_request_mode is :full' do
      let(:senec_request_mode) { :full }

      let(:mock_system_details) do
        {
          'casing' => {
            'temperatureInCelsius' => 34.451965,
          },
          'mcu' => {
            'mainControllerUnitState' => {
              'name' => 'AKKU_VOLL',
              'severity' => 'INFO',
            },
            'firmwareVersion' => '826',
          },
        }
      end

      it 'gets current_state' do
        expect(solectrus_record.current_state).to eq('AKKU VOLL')
      end

      it 'gets current_state_ok' do
        expect(solectrus_record.current_state_ok).to be(true)
      end

      it 'gets case_temp' do
        expect(solectrus_record.case_temp).to eq(34.5)
      end

      it 'gets application_version' do
        expect(solectrus_record.application_version).to eq('826')
      end
    end

    describe 'wallbox_charge_power' do
      context 'with wallbox' do
        let(:mock_systems) do
          [
            {
              'id' => 999_999,
              'controlUnitNumber' => '999999',
              'caseNumber' => '123456',
              'wallboxIds' => ['1'],
            },
          ]
        end

        let(:mock_wallbox) do
          {
            'id' => '1',
            'chargingCurrents' => {
              'currentApparentChargingPowerInKw' => 11.0,
            },
          }
        end

        it 'calculates total wallbox power' do
          expect(solectrus_record.wallbox_charge_power).to eq(11_000)
        end
      end

      context 'without wallbox' do
        let(:mock_systems) do
          [
            {
              'id' => 999_999,
              'controlUnitNumber' => '999999',
              'caseNumber' => '123456',
              'wallboxIds' => [],
            },
          ]
        end

        it 'returns nil' do
          expect(solectrus_record.wallbox_charge_power).to be_nil
        end
      end

      context 'when wallbox request is not responding' do
        let(:mock_systems) do
          [
            {
              'id' => 999_999,
              'controlUnitNumber' => '999999',
              'caseNumber' => '123456',
              'wallboxIds' => ['1'],
            },
          ]
        end

        let(:mock_wallbox) { nil }

        it 'returns nil instead of crashing' do
          expect(solectrus_record).to be_nil
        end

        it 'logs a clear error message' do
          solectrus_record
          expect(config.logger.error_messages).to include(
            'Error getting data from SENEC cloud: SENEC cloud not responding',
          )
        end
      end
    end

    context 'when Home.4' do
      let(:mock_system_details) do
        {
          'mcu' => {
            'mainControllerUnitState' => {
              'name' => 'RUN_GRID',
              'severity' => nil,
            },
            'firmwareVersion' => 'SENEC_OS_V_4_3_2',
          },
        }
      end

      it 'has no status' do
        expect(solectrus_record.current_state).to be_nil
      end

      it 'has no current_state_ok' do
        expect(solectrus_record.current_state_ok).to be_nil
      end
    end

    describe 'house_power' do
      context 'with wallbox' do
        let(:mock_systems) do
          [
            {
              'id' => 999_999,
              'controlUnitNumber' => '999999',
              'caseNumber' => '123456',
              'wallboxIds' => ['1'],
            },
          ]
        end

        let(:mock_wallbox) do
          {
            'id' => '1',
            'chargingCurrents' => {
              'currentApparentChargingPowerInKw' => 11.0,
            },
          }
        end

        it 'subtracts wallbox power from consumption' do
          # With consumption 4300W and wallbox 11000W: max(4300 - 11000, 0) = 0
          expect(solectrus_record.house_power).to eq(0)
        end
      end

      context 'without wallbox' do
        let(:mock_systems) do
          [
            {
              'id' => 999_999,
              'controlUnitNumber' => '999999',
              'caseNumber' => '123456',
              'wallboxIds' => [],
            },
          ]
        end

        let(:mock_dashboard) do
          {
            'systemId' => 999_999,
            'currently' => {
              'powerGenerationInW' => 4200.0,
              'powerConsumptionInW' => 900.0,
              'gridFeedInInW' => 1600.0,
              'gridDrawInW' => 100.0,
              'batteryChargeInW' => 0.0,
              'batteryDischargeInW' => 800.0,
              'batteryLevelInPercent' => 75.3,
              'selfSufficiencyInPercent' => 100.0,
            },
            'timestamp' => '2025-07-25T16:03:08Z',
          }
        end

        it 'returns unmodified consumption' do
          expect(solectrus_record.house_power).to eq(900)
        end
      end
    end

    context 'when cloud is not responding' do
      let(:mock_dashboard) { nil }

      it 'returns nil' do
        expect(solectrus_record).to be_nil
      end

      it 'logs a clear error message' do
        solectrus_record
        expect(config.logger.error_messages).to include(
          'Error getting data from SENEC cloud: SENEC cloud not responding',
        )
      end
    end

    context 'when systems endpoint is not responding' do
      let(:mock_systems) { nil }

      it 'returns nil instead of crashing' do
        expect(solectrus_record).to be_nil
      end

      it 'logs a clear error message' do
        solectrus_record
        expect(config.logger.error_messages).to include(
          'Error getting data from SENEC cloud: SENEC cloud not responding',
        )
      end
    end

    context 'with senec_ignore' do
      let(:config) do
        Config.from_env(
          senec_adapter: :cloud,
          senec_ignore: 'wallbox_charge_power,house_power',
          senec_system_id: nil,
        )
      end

      it 'removes keys for ignored fields' do
        expect(solectrus_record.to_hash.keys).not_to include(
          :wallbox_charge_power,
          :house_power,
        )
      end

      it 'contains others' do
        expect(solectrus_record.to_hash.keys).to include(:inverter_power)
      end
    end
  end
end
