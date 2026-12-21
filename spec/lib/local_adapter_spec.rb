require 'local_adapter'
require 'config'

describe LocalAdapter do
  subject(:adapter) do
    described_class.new(config:)
  end

  let(:config) { Config.from_env(senec_adapter: :local, senec_interval: 5) }
  let(:logger) { MemoryLogger.new }

  before do
    config.logger = logger
  end

  describe '#initialize' do
    before { adapter }

    it { expect(logger.info_messages).to include('Pulling from your local SENEC at https://senec.fritz.box every 5 seconds') }
  end

  describe '#connection' do
    subject { adapter.connection }

    it { is_expected.to be_a(Senec::Local::Connection) }
  end

  describe '#state_names', vcr: 'senec-local' do
    subject(:state_names) { adapter.state_names }

    it { is_expected.to be_a(Hash) }

    it 'has keys from 0..98' do
      expect(state_names.keys.sort).to eq((0..98).to_a)
    end

    it 'writes messages' do
      state_names

      expect(logger.info_messages).to include('Getting state names (language: de) from SENEC by parsing source code...')
      expect(logger.info_messages).to include('OK, got 99 state names')
    end

    context 'when retrying' do
      before do
        stub_const('LocalAdapter::MAX_RETRIES', 5)
        allow(adapter).to receive(:sleep) # rubocop:disable RSpec/SubjectStub
      end

      it 'retries on failure until it succeeds' do
        state_instance = instance_double(Senec::Local::State)
        allow(Senec::Local::State).to receive(:new).and_return(state_instance)
        call_count = 0
        allow(state_instance).to receive(:names) do
          call_count += 1
          raise StandardError, 'boom' if call_count == 1

          { 0 => 'OK', 1 => 'CHARGE' }
        end

        expect(state_names).to eq({ 0 => 'OK', 1 => 'CHARGE' })
        expect(logger.error_messages).to include(/Failed \(attempt 1\): boom\. Retrying in 1s/)
      end

      it 'falls back to numeric codes when names returns nil (regex did not match)' do
        state_instance = instance_double(Senec::Local::State)
        allow(Senec::Local::State).to receive(:new).and_return(state_instance)
        allow(state_instance).to receive(:names).and_return(nil)

        (0..98).each { |i| expect(state_names[i]).to eq(i.to_s) }
        expect(logger.error_messages).to include(/No state names found in source code/)
      end

      it 'falls back to numeric codes when names returns an empty hash' do
        state_instance = instance_double(Senec::Local::State)
        allow(Senec::Local::State).to receive(:new).and_return(state_instance)
        allow(state_instance).to receive(:names).and_return({})

        (0..98).each { |i| expect(state_names[i]).to eq(i.to_s) }
        expect(logger.error_messages).to include(/No state names found in source code/)
      end

      it 'gives up after MAX_RETRIES and re-raises' do
        stub_const('LocalAdapter::MAX_RETRIES', 2)
        allow(Senec::Local::State).to receive(:new).and_raise(StandardError, 'boom')

        expect { state_names }.to raise_error(StandardError, 'boom')
      end
    end
  end

  describe '#solectrus_record', vcr: 'senec-local' do
    subject(:solectrus_record) { adapter.solectrus_record }

    it { is_expected.to be_a(SolectrusRecord) }

    it 'has an automatic id' do
      expect(solectrus_record.id).to eq(1)
    end

    it 'has a valid measure_time' do
      expect(solectrus_record.measure_time).to be > 1_700_000_000
    end

    it 'has a valid current_state' do
      expect(solectrus_record.current_state).to be_a(String)
    end

    it 'handles errors' do
      allow(Senec::Local::Request).to receive(:new).and_raise(StandardError)

      solectrus_record
      expect(logger.error_messages).to include(/Error getting data from SENEC at/)
    end

    context 'with senec_ignore' do
      let(:config) do
        Config.from_env(
          senec_adapter: :local,
          senec_ignore: 'wallbox_charge_power,house_power',
        )
      end

      it 'removes keys for ignored fields' do
        expect(solectrus_record.to_hash.keys).not_to include(:wallbox_charge_power, :house_power)
      end

      it 'contains others' do
        expect(solectrus_record.to_hash.keys).to include(:inverter_power, :measure_time, :current_state)
      end
    end

    it 'contains voltage and frequency of the grid meter' do
      expect(solectrus_record.to_hash).to include(
        grid_voltage_l1: 235.8, grid_voltage_l2: 236.1, grid_voltage_l3: 235.9, grid_frequency: 50.08,
      )
    end

    it 'asks SENEC for the grid meter' do
      allow(Senec::Local::Request).to receive(:new).and_call_original

      solectrus_record

      expect(Senec::Local::Request).to have_received(:new)
        .with(hash_including(body: LocalAdapter::GRID_VOLTAGE_REQUEST))
    end

    context 'when the grid meter is not readable' do
      before do
        allow_any_instance_of(Senec::Local::Request).to receive(:grid_voltage) # rubocop:disable RSpec/AnyInstance
          .and_raise(Senec::Local::Error, 'Value missing for PM1OBJ1.U_AC')
      end

      it 'still returns the other fields' do
        expect(solectrus_record.to_hash).to include(:inverter_power)
        expect(solectrus_record.to_hash).not_to include(:grid_voltage_l1)
      end

      it 'logs the error once' do
        2.times { adapter.solectrus_record }

        expect(logger.error_messages.grep(/Grid meter not readable/).size).to eq(1)
      end
    end

    context 'when all fields of the grid meter are ignored' do
      let(:config) do
        Config.from_env(senec_adapter: :local, senec_ignore: LocalAdapter::GRID_FIELDS.join(','))
      end

      it 'does not ask SENEC for the grid meter' do
        allow(Senec::Local::Request).to receive(:new).and_call_original

        solectrus_record

        expect(Senec::Local::Request).to have_received(:new).with(hash_including(body: Senec::Local::BASIC_REQUEST))
      end
    end

    it 'does not contain corrected fields by default' do
      expect(solectrus_record.to_hash.keys).not_to include(:wallbox_charge_power_corrected, :house_power_corrected)
    end

    context 'with senec_wallbox_power_factors' do
      let(:config) do
        Config.from_env(senec_adapter: :local, senec_wallbox_power_factors: '5600:0.78,6000:0.89,12000:1.00')
      end

      def stub_senec(**values)
        values.each do |method, value|
          allow_any_instance_of(Senec::Local::Request).to receive(method).and_return(value) # rubocop:disable RSpec/AnyInstance
        end
      end

      it 'logs the correction' do
        adapter

        expect(logger.info_messages).to include(/Correcting wallbox and house power/)
      end

      it 'copies the original values if the car does not charge' do
        expect(solectrus_record.house_power).to be_positive
        expect(solectrus_record.to_hash).to include(
          wallbox_charge_power_corrected: 0, house_power_corrected: solectrus_record.house_power,
        )
      end

      # Real values from 2022-03-14, the house used 527 W after the charge
      it 'corrects both values during a charge' do
        stub_senec(inverter_power: 3277.0, grid_power: 1606.0, bat_power: 0.0,
                   wallbox_charge_power: [5581.0, 0.0, 0.0, 0.0], house_power: 0.0,)

        expect(solectrus_record.to_hash).to include(
          wallbox_charge_power: 5581, house_power: 0,
          wallbox_charge_power_corrected: 4353, house_power_corrected: 530,
        )
      end

      it 'takes export and charging of the battery into account' do
        stub_senec(inverter_power: 9000.0, grid_power: -2000.0, bat_power: 1500.0,
                   wallbox_charge_power: [5600.0, 0.0, 0.0, 0.0], house_power: 0.0,)

        expect(solectrus_record.to_hash).to include(wallbox_charge_power_corrected: 4368, house_power_corrected: 1132)
      end

      it 'takes discharging of the battery into account' do
        stub_senec(inverter_power: 0.0, grid_power: 3000.0, bat_power: -2000.0,
                   wallbox_charge_power: [5600.0, 0.0, 0.0, 0.0], house_power: 0.0,)

        expect(solectrus_record.to_hash).to include(wallbox_charge_power_corrected: 4368, house_power_corrected: 632)
      end

      it 'limits the wallbox to the available power' do
        stub_senec(inverter_power: 3000.0, grid_power: 0.0, bat_power: 0.0,
                   wallbox_charge_power: [5200.0, 0.0, 0.0, 0.0], house_power: 0.0,)

        expect(solectrus_record.to_hash).to include(wallbox_charge_power_corrected: 3000, house_power_corrected: 0)
      end

      it 'is never negative if the values do not match each other' do
        stub_senec(inverter_power: 0.0, grid_power: -50.0, bat_power: 0.0,
                   wallbox_charge_power: [5600.0, 0.0, 0.0, 0.0], house_power: 0.0,)

        expect(solectrus_record.to_hash).to include(wallbox_charge_power_corrected: 0, house_power_corrected: 0)
      end
    end
  end
end
