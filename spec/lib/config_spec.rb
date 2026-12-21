require 'config'

describe Config do
  let(:valid_influx_options) do
    {
      influx_host: 'influx.example.com',
      influx_token: 'this.is.just.an.example',
      influx_org: 'solectrus',
      influx_bucket: 'SENEC',
    }
  end

  let(:valid_local_options) do
    valid_influx_options.merge(
      senec_host: '1.2.3.4',
    )
  end

  let(:valid_cloud_options) do
    valid_influx_options.merge(
      senec_adapter: 'cloud',
      senec_username: 'mail@example.com',
      senec_password: 'secret',
    )
  end

  describe '#initialize' do
    it 'raises an error for empty options' do
      expect { described_class.new }.to raise_error(Exception)
    end

    it 'raises an error for invalid INFLUX_SCHEMA' do
      expect do
        described_class.new(**valid_local_options, influx_schema: 'foo')
      end.to raise_error(Exception, /URL is invalid/)
    end

    it 'raises an error for missing INFLUX_HOST' do
      expect do
        described_class.new(**valid_local_options, influx_host: nil)
      end.to raise_error(Exception, /INFLUX_HOST is missing/)
    end

    it 'raises an error for missing INFLUX_ORG' do
      expect do
        described_class.new(**valid_local_options, influx_org: nil)
      end.to raise_error(Exception, /INFLUX_ORG is missing/)
    end

    it 'raises an error for missing INFLUX_BUCKET' do
      expect do
        described_class.new(**valid_local_options, influx_bucket: nil)
      end.to raise_error(Exception, /INFLUX_BUCKET is missing/)
    end

    it 'raises an error for missing INFLUX_TOKEN' do
      expect do
        described_class.new(**valid_local_options, influx_token: nil)
      end.to raise_error(Exception, /INFLUX_TOKEN is missing/)
    end

    context 'when local' do
      it 'initializes with valid options' do
        expect { described_class.new(**valid_local_options) }.not_to raise_error
      end

      it 'raises an error for invalid SENEC_SCHEMA' do
        expect do
          described_class.new(**valid_local_options, senec_schema: 'httpss')
        end.to raise_error(Exception, /URL is invalid/)
      end

      it 'limits SENEC_INTERVAL for local adapter' do
        config = described_class.new(**valid_local_options, senec_adapter: :local, senec_interval: 1)

        expect(config.senec_interval).to eq(5)
      end

      it 'limits SENEC_INTERVAL for cloud adapter' do
        config = described_class.new(**valid_cloud_options, senec_adapter: :cloud, senec_interval: 1)

        expect(config.senec_interval).to eq(60)
      end
    end

    context 'when cloud' do
      it 'raises an error for missing SENEC_USERNAME' do
        expect do
          described_class.new(**valid_cloud_options, senec_username: nil)
        end.to raise_error(Exception, /SENEC_USERNAME is missing/)
      end

      it 'raises an error for invalid SENEC_USERNAME' do
        expect do
          described_class.new(**valid_cloud_options, senec_username: 'foo')
        end.to raise_error(Exception, /SENEC_USERNAME is invalid/)
      end

      it 'raises an error for missing SENEC_PASSWORD' do
        expect do
          described_class.new(**valid_cloud_options, senec_password: nil)
        end.to raise_error(Exception, /SENEC_PASSWORD is missing/)
      end

      it 'raises an error for invalid SENEC_TOTP_URI' do
        expect do
          described_class.new(**valid_cloud_options, senec_totp_uri: 'this is not a URI')
        end.to raise_error(Exception, /SENEC_TOTP_URI is not a valid URI/)

        expect do
          described_class.new(**valid_cloud_options, senec_totp_uri: 'ftp://example.com')
        end.to raise_error(Exception, %r{SENEC_TOTP_URI must start with otpauth://})

        expect do
          described_class.new(**valid_cloud_options, senec_totp_uri: 'otpauth://totp/SENEC:mail%40example.com')
        end.to raise_error(Exception, /SENEC_TOTP_URI must contain a secret parameter/)
      end

      it 'accepts valid SENEC_TOTP_URI' do
        senec_totp_uri =
          'otpauth://totp/SENEC:mail%40example.com' \
            '?secret=XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX' \
            '&digits=6' \
            '&algorithm=SHA1' \
            '&issuer=SENEC' \
            '&period=30'

        config = described_class.new(**valid_cloud_options, senec_totp_uri:)

        expect(config.senec_totp_uri).to eq(senec_totp_uri)
      end
    end
  end

  describe 'senec methods' do
    context 'when local' do
      subject(:config) { described_class.new(**valid_local_options) }

      it 'returns correct senec_adapter' do
        expect(config.senec_adapter).to eq(:local)
      end

      it 'returns correct senec_host' do
        expect(config.senec_host).to eq('1.2.3.4')
      end

      it 'returns default senec_schema' do
        expect(config.senec_schema).to eq(:https)
      end

      it 'returns default senec_interval' do
        expect(config.senec_interval).to eq(5)
      end

      it 'returns default senec_ignore' do
        expect(config.senec_ignore).to eq([])
      end

      it 'returns correct adapter' do
        expect(config.adapter).to be_a(LocalAdapter)
      end
    end

    context 'when cloud' do
      subject(:config) { described_class.new(**valid_cloud_options) }

      it 'returns correct senec_adapter' do
        expect(config.senec_adapter).to eq(:cloud)
      end

      it 'returns correct adapter' do
        expect(config.adapter).to be_a(CloudAdapter)
      end

      it 'returns default senec_interval' do
        expect(config.senec_interval).to eq(60)
      end

      it 'returns default senec_ignore' do
        expect(config.senec_ignore).to eq([])
      end

      it 'returns default senec_request_mode' do
        expect(config.senec_request_mode).to eq(:minimal)
      end

      context 'when senec_request_mode is minimal' do
        subject(:config) do
          described_class.new(**valid_cloud_options, senec_request_mode: 'minimal')
        end

        it 'returns senec_request_mode as minimal' do
          expect(config.senec_request_mode).to eq(:minimal)
        end
      end

      context 'when senec_request_mode is full' do
        subject(:config) do
          described_class.new(**valid_cloud_options, senec_request_mode: 'full')
        end

        it 'returns senec_request_mode as full' do
          expect(config.senec_request_mode).to eq(:full)
        end
      end
    end

    context 'when ignoring single field' do
      subject(:config) do
        described_class.new(**valid_cloud_options, senec_ignore: 'wallbox_charge_power')
      end

      it 'returns senec_ignore with single element' do
        expect(config.senec_ignore).to eq([:wallbox_charge_power])
      end
    end

    context 'when ignoring multiple fields' do
      subject(:config) do
        described_class.new(**valid_cloud_options, senec_ignore: 'wallbox_charge_power,house_power')
      end

      it 'returns senec_ignore with multiple elements' do
        expect(config.senec_ignore).to eq(%i[wallbox_charge_power house_power])
      end
    end

    context 'when ignoring non-existing field' do
      subject(:config) { described_class.new(**valid_cloud_options, senec_ignore: 'foo') }

      it 'fails' do
        expect { config.senec_ignore }.to raise_error(Exception, /SENEC_IGNORE contains unknown field: foo/)
      end
    end

    context 'when senec_wallbox_power_factors is missing' do
      it 'has no wallbox_curve' do
        expect(described_class.new(**valid_local_options).wallbox_curve).to be_nil
        expect(described_class.new(**valid_local_options, senec_wallbox_power_factors: '').wallbox_curve).to be_nil
      end
    end

    context 'when senec_wallbox_power_factors is valid' do
      subject(:config) { described_class.new(**valid_local_options, senec_wallbox_power_factors: '5600:0.78,12000:1') }

      it 'has a wallbox_curve' do
        expect(config.wallbox_curve.active_power(12_000)).to eq(12_000)
      end
    end

    context 'when senec_wallbox_power_factors is invalid' do
      it 'fails' do
        expect do
          described_class.new(**valid_local_options, senec_wallbox_power_factors: 'foo')
        end.to raise_error(Exception, /SENEC_WALLBOX_POWER_FACTORS is invalid: expected format/)
      end
    end

    context 'when senec_wallbox_power_factors is used with the cloud adapter' do
      it 'fails' do
        expect do
          described_class.new(**valid_cloud_options, senec_wallbox_power_factors: '5600:0.78')
        end.to raise_error(Exception, /SENEC_WALLBOX_POWER_FACTORS requires SENEC_ADAPTER=local/)
      end
    end

    context 'when senec_request_mode is invalid' do
      it 'fails with invalid value' do
        expect do
          described_class.new(**valid_cloud_options, senec_request_mode: 'invalid')
        end.to raise_error(Exception, /SENEC_REQUEST_MODE is invalid: invalid/)
      end
    end

    context 'when senec_request_mode is nil' do
      subject(:config) do
        described_class.new(**valid_cloud_options, senec_request_mode: nil)
      end

      it 'returns default senec_request_mode as minimal' do
        expect(config.senec_request_mode).to eq(:minimal)
      end
    end
  end

  describe 'influx methods' do
    subject(:config) { described_class.new(**valid_local_options) }

    it 'returns correct influx_host' do
      expect(config.influx_host).to eq('influx.example.com')
    end

    it 'returns correct influx_schema' do
      expect(config.influx_schema).to eq(:http)
    end

    it 'returns default influx_port' do
      expect(config.influx_port).to eq(8086)
    end

    it 'returns correct influx_token' do
      expect(config.influx_token).to eq('this.is.just.an.example')
    end

    it 'returns correct influx_org' do
      expect(config.influx_org).to eq('solectrus')
    end

    it 'returns correct influx_bucket' do
      expect(config.influx_bucket).to eq('SENEC')
    end

    it 'returns correct influx_measurement' do
      expect(config.influx_measurement).to eq('SENEC')
    end
  end
end
