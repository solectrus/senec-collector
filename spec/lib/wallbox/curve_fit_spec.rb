require 'power_factor_curve'
require 'wallbox/charge'
require 'wallbox/curve_fit'

describe Wallbox::CurveFit do
  describe '.values' do
    let(:samples) do
      FakeHistory.samples(
        [[0, 300, 300]] + ([[5600, 0, 4668]] * 8) + [[7000, 0, 6000], [400, 0, 600], [5600, 0, nil], [0, 300, 300]],
      )
    end
    let(:charge) { Wallbox::Charge.new(start: samples[1].seconds, stop: samples[-2].seconds, samples:) }

    it 'uses only samples with a constant power' do
      expect(described_class.values(charge)).to eq([[5600, 0.78]])
    end
  end

  describe '.call' do
    it 'finds the points where the factor changes' do
      values = (5000..12_000).step(20).map do |apparent|
        [apparent.to_f, apparent < 8000 ? 0.7 + ((apparent - 5000) * 0.0001) : 1.0]
      end
      curve = PowerFactorCurve.parse(described_class.call(values))

      expect(curve.active_power(6000)).to be_within(100).of(4800)
      expect(curve.active_power(7000)).to be_within(100).of(6300)
      expect(curve.active_power(11_000)).to eq(11_000)
    end

    it 'limits the factor to 1 and removes useless points' do
      expect(described_class.call((5000..6000).step(10).map { [it.to_f, 1.1] })).to match(/\A\d+:1.0\z/)
    end

    it 'returns nil without enough values' do
      expect(described_class.call([])).to be_nil
      expect(described_class.call([[5600.0, 0.78]] * 4)).to be_nil
    end
  end
end
