require 'power_factor_curve'
require 'wallbox/backfill_command'

describe Wallbox::BackfillCommand do
  subject(:command) do
    described_class.new(history:, period:, curve: PowerFactorCurve.parse('5600:0.78,12000:1'), logger:, write:)
  end

  let(:logger) { MemoryLogger.new }
  let(:history) { FakeHistory.new(samples) }
  let(:period) { Wallbox::Period.new(history:, to: Date.new(2024, 1, 11)) }
  let(:write) { true }
  let(:samples) { FakeHistory.samples(([[0, 300, 300]] * 3) + charging + ([[0, 301, 300]] * 3)) }
  let(:charging) { [[5600, 0, 4900]] * 3 }
  let(:written) { history.written.map { it.drop(1) } }

  it 'writes the corrected values for each sample' do
    command.run

    expect(written).to eq(([[0, 300]] * 3) + ([[4368, 532]] * 3) + ([[0, 301]] * 3))
    expect(history.written.map(&:first)).to eq(samples.map(&:time))
    expect(logger.info_messages).to include("\n9 samples written")
  end

  it 'copies the values of days without a charge' do
    history = FakeHistory.new(FakeHistory.samples([[0, 300, 300], [nil, 310, 310]]))
    described_class.new(history:, period:, curve: PowerFactorCurve.parse('5600:0.78'), logger:, write:).run

    expect(history.written.map { it.drop(1) }).to eq([[0, 300], [nil, 310]])
  end

  context 'without a balance' do
    let(:charging) { [[5600, 0, nil]] * 3 }

    it 'does not write the samples' do
      command.run

      expect(written).to eq(([[0, 300]] * 3) + ([[0, 301]] * 3))
      expect(logger.info_messages.join).to match(/^all .* 0 +3$/).and include('6 samples written')
    end
  end

  context 'without a wallbox power in between' do
    let(:charging) { [[5600, 0, 4900], [nil, 0, 4900], [5600, 0, 4900]] }

    it 'does not write this sample' do
      command.run

      expect(written).to eq(([[0, 300]] * 3) + ([[4368, 532]] * 2) + ([[0, 301]] * 3))
      expect(logger.info_messages.join).to match(/^all .* 0 +1$/)
    end
  end

  context 'with values that an old firmware limited' do
    let(:charging) { [[4900, 0, 4900]] * 3 }

    it 'uses the load of the house before and after the charge' do
      command.run

      expect(written[3..5]).to eq([[4600, 300]] * 3)
      expect(logger.info_messages.join).to match(/^all .* 3 +0$/)
    end
  end

  context 'with a single value that is equal to the balance' do
    let(:charging) { [[5600, 0, 4900], [4900, 0, 4900], [5600, 0, 4900]] }

    it 'uses the curve' do
      command.run

      expect(written[4]).to eq([3822, 1078])
    end
  end

  context 'without write' do
    let(:write) { false }
    let(:charging) { [[5600, 0, 4900]] * 721 }

    it 'only shows the energy' do
      command.run

      expect(history.written).to be_empty
      expect(logger.info_messages.join("\n")).to match(/^2024 \| +6 +4 +-1 \| +0 +1 +\+1 \| +0 +0$/)
        .and include('Nothing was written')
    end
  end

  it 'shows how to continue after an error' do
    allow(history).to receive(:write).and_raise(Interrupt)

    expect { command.run }.to raise_error(Interrupt)
    expect(logger.error_messages).to include("\nStopped at 2024-01-10. To continue, add --from 2024-01-10")
  end
end
