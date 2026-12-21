require 'power_factor_curve'

describe PowerFactorCurve do
  subject(:curve) { described_class.parse('5600:0.78,6000:0.90,12000:1') }

  describe '#active_power' do
    it 'uses the factor of a point' do
      expect(curve.active_power(5600)).to be_within(0.01).of(4368)
      expect(curve.active_power(6000)).to be_within(0.01).of(5400)
    end

    it 'interpolates between two points' do
      expect(curve.active_power(5800)).to be_within(0.01).of(5800 * 0.84)
      expect(curve.active_power(9000)).to be_within(0.01).of(9000 * 0.95)
    end

    it 'uses the nearest point outside of the curve' do
      expect(curve.active_power(1000)).to be_within(0.01).of(780)
      expect(curve.active_power(22_000)).to eq(22_000)
    end

    it 'returns 0 for 0' do
      expect(curve.active_power(0)).to eq(0)
    end

    it 'supports a single point' do
      expect(described_class.parse('5600:0.5').active_power(8000)).to eq(4000)
    end
  end

  describe '.parse' do
    ['foo', '5600', '5600:0.78,', '5600:0.78, 6000:0.9', '5600:-0.5', '5600:0,78'].each do |string|
      it "rejects the format of '#{string}'" do
        expect { described_class.parse(string) }.to raise_error(ArgumentError, /expected format/)
      end
    end

    it 'rejects points that do not increase' do
      expect { described_class.parse('6000:0.9,5600:0.78') }.to raise_error(ArgumentError, /must increase/)
      expect { described_class.parse('6000:0.9,6000:0.8') }.to raise_error(ArgumentError, /must increase/)
    end

    it 'rejects factors out of range' do
      expect { described_class.parse('5600:0') }.to raise_error(ArgumentError, /greater than 0/)
      expect { described_class.parse('5600:1.1') }.to raise_error(ArgumentError, /up to 1/)
    end
  end
end
