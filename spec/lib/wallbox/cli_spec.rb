require 'config'
require 'wallbox/cli'

describe Wallbox::Cli do
  subject(:cli) { described_class.new(config:) }

  let(:logger) { MemoryLogger.new }
  let(:config) do
    Config.new(senec_host: 'senec.local', influx_host: 'influx.local', influx_token: 'token', influx_org: 'org',
               influx_bucket: 'bucket',).tap { it.logger = logger }
  end
  let(:history) { FakeHistory.new(FakeHistory.samples([[0, 300, 300], [5600, 0, 4900], [0, 300, 300]])) }

  before { allow(Wallbox::History).to receive(:new).and_return(history) }

  it 'runs the curve' do
    expect(cli.run(%w[wallbox:curve --to 2024-01-10])).to eq(0)
    expect(logger.info_messages.first).to eq('Reading the charges, 2024-01-10 to 2024-01-10')
  end

  {
    %w[foo] => 'Unknown command: foo',
    %w[wallbox:curve foo] => 'Unknown argument: foo',
    %w[wallbox:curve --write] => 'invalid option: --write',
    %w[wallbox:curve --from foo] => 'Invalid date: foo',
    %w[wallbox:curve --to 2020-01-01] => 'No data between 2024-01-10 and 2020-01-01',
  }.each do |arguments, message|
    it "rejects #{arguments.join(' ')}" do
      expect(cli.run(arguments)).to eq(1)
      expect(logger.error_messages.first).to start_with(message)
    end
  end

  it 'reports an error of InfluxDB' do
    allow(history).to receive(:charges).and_raise(Wallbox::History::Error, 'InfluxDB: 401')

    expect(cli.run(%w[wallbox:curve])).to eq(1)
    expect(logger.error_messages).to eq(['InfluxDB: 401'])
  end

  context 'without data' do
    let(:history) { FakeHistory.new([]) }

    it 'fails' do
      expect(cli.run(%w[wallbox:curve])).to eq(1)
      expect(logger.error_messages).to eq(['No data found'])
    end
  end
end
