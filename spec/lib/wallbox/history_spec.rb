require 'config'
require 'wallbox/history'

describe Wallbox::History do
  subject(:history) { described_class.new(config) }

  let(:config) do
    Config.new(senec_host: 'senec.local', influx_host: 'influx.local', influx_schema: :https, influx_port: 443,
               influx_token: 'token', influx_org: 'org', influx_bucket: 'bucket', influx_measurement: 'My SENEC',)
  end
  let(:query_url) { 'https://influx.local/api/v2/query?org=org' }
  let(:write_url) { 'https://influx.local/api/v2/write?bucket=bucket&org=org&precision=ns' }

  before { allow(Kernel).to receive(:sleep) }

  def stub_query(*rows)
    csv = [',result,table,_time,_value,_field', *rows.map { ",_result,0,#{it}" }, '', ''].join("\r\n")
    stub_request(:post, query_url).to_return(body: csv)
  end

  describe '#first_date' do
    it 'returns the date of the first record' do
      stub_query('2020-11-27T12:00:00Z,300,house_power')

      expect(history.first_date).to eq(Date.new(2020, 11, 27))
    end

    it 'returns the earliest date of all fields' do
      stub_query('2021-03-01T12:00:00Z,0,wallbox_charge_power', '2020-11-27T12:00:00Z,300,house_power')

      expect(history.first_date).to eq(Date.new(2020, 11, 27))
    end

    it 'does not need the house power' do
      request = stub_query('2021-03-01T12:00:00Z,0,wallbox_charge_power')

      expect(history.first_date).to eq(Date.new(2021, 3, 1))
      expect(request.with { it.body.include?('wallbox_charge_power') }).to have_been_requested
    end

    it 'returns nil without data' do
      stub_request(:post, query_url).to_return(body: "\r\n")

      expect(history.first_date).to be_nil
    end
  end

  describe '#charges' do
    it 'splits the charges at long gaps' do
      stub_query(*%w[12:00:00 12:05:00 12:11:00 12:11:05].map { "2024-01-10T#{it}Z,5600,wallbox_charge_power" })
      start = Time.utc(2024, 1, 10, 12).to_i

      expect(history.charges(start, start + 3600)).to eq([[start, start + 300], [start + 660, start + 665]])
    end
  end

  describe '#samples' do
    it 'merges the fields to samples' do
      request = stub_query(
        '2024-01-10T12:00:05.5Z,310,house_power',
        '2024-01-10T12:00:00Z,0,house_power',
        '2024-01-10T12:00:00Z,5600,wallbox_charge_power',
        '2024-01-10T12:00:00Z,100.4,inverter_power',
        '2024-01-10T12:00:00Z,5000,grid_power_plus',
        '2024-01-10T12:00:00Z,20,grid_power_minus',
        '2024-01-10T12:00:00Z,30,bat_power_minus',
        '2024-01-10T12:00:00Z,10,bat_power_plus',
      )
      time = Time.utc(2024, 1, 10, 12).to_i * 1_000_000_000

      expect(history.samples(0, 60)).to eq(
        [
          Wallbox::Sample.new(time:, wallbox: 5600, house: 0, balance: 5100),
          Wallbox::Sample.new(time: time + 5_500_000_000, wallbox: nil, house: 310, balance: nil),
        ],
      )
      expect(request.with { it.body.include?('inverter_power') && it.body.include?('My SENEC') }).to have_been_requested
    end

    it 'has no balance if one of its fields is missing' do
      stub_query(
        *%w[inverter_power grid_power_plus bat_power_plus bat_power_minus].map { "2024-01-10T12:00:00Z,100,#{it}" },
      )

      expect(history.samples(0, 60).map(&:balance)).to eq([nil])
    end

    it 'reads only two fields without the balance' do
      request = stub_query('2024-01-10T12:00:00Z,310,house_power')
      history.samples(0, 60, balance: false)

      expect(request.with { !it.body.include?('inverter_power') }).to have_been_requested
    end
  end

  describe '#samples with SENEC_IGNORE' do
    before { config.senec_ignore = [:wallbox_charge_power] }

    it 'leaves out samples without a wallbox power' do
      stub_query(
        '2024-01-10T12:00:00Z,0,wallbox_charge_power',
        '2024-01-10T12:00:00Z,300,house_power',
        '2024-01-10T12:00:05Z,310,house_power',
      )

      expect(history.samples(0, 60, balance: false).map(&:house)).to eq([300])
    end
  end

  describe '#write' do
    it 'writes only the corrected fields, as integers' do
      request = stub_request(:post, write_url).to_return(status: 204)
      history.write([[1, 4368, 532], [2, nil, 310], [3, nil, nil]])

      expect(request.with(body: <<~LINES.chomp)).to have_been_requested
        My\\ SENEC wallbox_charge_power_corrected=4368i,house_power_corrected=532i 1
        My\\ SENEC house_power_corrected=310i 2
      LINES
    end
  end

  describe '#write with SENEC_IGNORE' do
    before { config.senec_ignore = [:house_power_corrected] }

    it 'leaves out the ignored field' do
      request = stub_request(:post, write_url).to_return(status: 204)
      history.write([[1, 4368, 532]])

      expect(request.with(body: 'My\\ SENEC wallbox_charge_power_corrected=4368i 1')).to have_been_requested
    end
  end

  describe 'errors' do
    it 'tries again after a temporary error' do
      stub_request(:post, query_url).to_timeout.then.to_return(status: 503).then.to_return(body: "\r\n")

      expect(history.charges(0, 60)).to eq([])
      expect(Kernel).to have_received(:sleep).twice
    end

    it 'tries again after a network error that the client does not know' do
      stub_request(:post, query_url).to_raise(SocketError).then.to_raise(Errno::EHOSTUNREACH).then.to_return(body: "\r\n")

      expect(history.charges(0, 60)).to eq([])
      expect(Kernel).to have_received(:sleep).twice
    end

    it 'reports an unknown host' do
      stub_request(:post, query_url).to_raise(SocketError.new('unknown host'))

      expect { history.first_date }.to raise_error(described_class::Error, 'InfluxDB: unknown host')
    end

    it 'reports an error in the middle of the response' do
      stub_request(:post, query_url).to_return(
        body: ",result,table,_time,_value,_field\r\n,_result,0,2024-01-10T12:00:00Z,300,house_power\r\n\r\n" \
              "error,reference\r\nmemory limit exceeded,\r\n",
      )

      expect { history.samples(0, 60) }.to raise_error(described_class::Error, /\AInfluxDB: memory limit exceeded/)
    end

    it 'stops after 5 attempts' do
      stub_request(:post, query_url).to_return(status: 503, body: 'busy')

      expect { history.first_date }.to raise_error(described_class::Error, 'InfluxDB: 503 busy')
      expect(Kernel).to have_received(:sleep).exactly(4).times
    end

    it 'explains missing access' do
      stub_request(:post, query_url).to_return(status: 401, body: '{"code":"unauthorized","message":"unauthorized access"}')

      expect { history.first_date }.to raise_error(described_class::Error, /401 unauthorized access\nMake sure that INFLUX_HOST/)
      expect(Kernel).not_to have_received(:sleep)
    end
  end
end
