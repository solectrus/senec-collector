require 'wallbox/curve_command'

describe Wallbox::CurveCommand do
  subject(:command) { described_class.new(history:, period: Wallbox::Period.new(history:, to: Date.new(2024, 2, 1)), logger:) }

  let(:logger) { MemoryLogger.new }
  let(:history) { FakeHistory.new(samples) }
  let(:output) { logger.info_messages.join("\n") }

  # One charge every two hours
  def charges(count, charging, idle: [0, 300, 300])
    Array.new(count) do |index|
      FakeHistory.samples([idle, *charging, idle], start: FakeHistory::START + (index * 7200))
    end.flatten
  end

  context 'with enough charges' do
    let(:samples) { charges(100, [[5600, 0, 4668]] * 720) }

    it 'suggests a curve' do
      command.run

      expect(output).to include('SENEC_WALLBOX_POWER_FACTORS=5600:0.78')
        .and match(/^all +\| +100 \| +559 \| +436 \| +436$/)
        .and include('The median is 0.0 %')
      expect(output).not_to include('rough estimate')
    end
  end

  context 'with some charges' do
    let(:samples) { charges(20, [[5600, 0, 4668]] * 10) }

    it 'warns about the accuracy' do
      command.run

      expect(output).to include('SENEC_WALLBOX_POWER_FACTORS=5600:0.78').and include('only 20 charges')
      expect(output).not_to include('Deviation')
    end
  end

  context 'with charges that are not usable' do
    let(:samples) do
      charges(1, [[4400, 0, 4400]] * 10) +
        charges(1, [[5600, 0, 4668]] * 10, idle: [nil, 300, 300]).map { it.with(time: it.time + (14_400 * 1_000_000_000)) }
    end

    it 'does not suggest a curve' do
      command.run

      expect(output).to include('0 charges are usable. Not usable: 1 with a power that an old firmware limited, 1 without')
      expect(logger.error_messages).to eq(['There are too few charges for a curve'])
    end
  end
end
