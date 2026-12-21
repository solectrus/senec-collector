require 'wallbox/charge'

describe Wallbox::Charge do
  subject(:charge) { described_class.new(start: samples[3].seconds, stop: samples[-4].seconds, samples:) }

  let(:samples) { FakeHistory.samples(([[0, 300, 300]] * 3) + charging + ([[0, 500, 500]] * 3)) }
  let(:charging) { [[5000, 200, 4400]] * 5 }

  it 'interpolates the load of the house' do
    expect(charge.base_at(charge.start)).to eq(300)
    expect(charge.base_at(charge.start + 10)).to eq(400)
    expect(charge.base_at(charge.stop)).to eq(500)
  end

  it 'measures the active power' do
    expect(charge.measured(samples[3])).to eq(4100)
  end

  it { is_expected.to be_base }
  it { is_expected.not_to be_legacy }

  context 'when the power is limited to the balance' do
    let(:charging) { [[4400, 0, 4400]] * 5 }

    it { is_expected.to be_legacy }
  end

  context 'when the power is equal to the balance by chance' do
    let(:charging) { ([[4400, 0, 4400]] * 3) + ([[5000, 0, 4400]] * 5) }

    it { is_expected.not_to be_legacy }
  end

  context 'when another charge is close' do
    let(:charges) do
      history = FakeHistory.new(
        FakeHistory.samples(
          [[0, 300, 300], *([[4400, 0, 4400]] * 10), *([[0, 300, 300]] * 100), *([[5000, 200, 4400]] * 5), [0, 300, 300]],
        ),
      )
      history.charges(FakeHistory::START, FakeHistory::START + 3600).map { |start, stop| described_class.load(history, start, stop) }
    end

    it 'uses only its own samples' do
      expect(charges.map { it.charging.size }).to eq([10, 5])
      expect(charges.map(&:legacy?)).to eq([true, false])
    end
  end

  context 'without samples before the charge' do
    let(:samples) { FakeHistory.samples(([[nil, 300, 300]] * 3) + charging + ([[0, 500, 500]] * 3)) }

    it 'uses the load after the charge' do
      expect(charge).not_to be_base
      expect(charge.base_at(charge.start)).to eq(500)
    end
  end
end
