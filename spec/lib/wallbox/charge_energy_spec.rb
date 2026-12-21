require 'power_factor_curve'
require 'wallbox/charge'
require 'wallbox/charge_energy'

describe Wallbox::ChargeEnergy do
  subject(:energy) { described_class.new(charge) }

  let(:charge) { Wallbox::Charge.new(start: samples[1].seconds, stop: samples[-2].seconds, samples:) }
  let(:samples) { FakeHistory.samples([[0, 300, 300], *charging, [0, 300, 300]]) }
  let(:charging) { [[6000, 0, 5700]] * 13 }

  it 'adds up the energy' do
    expect(energy.apparent).to be_within(0.001).of(0.1)
    expect(energy.measured).to be_within(0.001).of(0.09)
    expect(energy.corrected(PowerFactorCurve.parse('6000:0.9'))).to be_within(0.001).of(0.09)
  end

  context 'with a short pause' do
    let(:charging) { ([[6000, 0, 5700]] * 12) + ([[0, 300, 300]] * 50) + ([[6000, 0, 5700]] * 13) }

    it 'does not count the pause' do
      expect(energy.apparent).to be_within(0.001).of(0.2)
      expect(energy.measured).to be_within(0.001).of(0.18)
    end
  end

  context 'with samples without a balance' do
    let(:charging) { ([[6000, 0, 5700]] * 12) + ([[6000, 0, nil]] * 12) + ([[6000, 0, 5700]] * 13) }

    it 'does not count these samples' do
      expect(energy.apparent).to be_within(0.001).of(0.2)
    end
  end
end
