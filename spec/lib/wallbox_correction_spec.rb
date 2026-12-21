require 'wallbox_correction'
require 'power_factor_curve'

describe WallboxCorrection do
  subject(:correction) { described_class.new(PowerFactorCurve.parse('5600:0.78,12000:1')) }

  it 'keeps the values without a charge' do
    expect(correction.call(wallbox: 0, house: 500, balance: 503)).to eq([0, 500])
  end

  it 'splits the balance into wallbox and house' do
    expect(correction.call(wallbox: 5600, house: 0, balance: 4900)).to eq([4368, 532])
  end

  it 'limits the wallbox to the balance' do
    expect(correction.call(wallbox: 5600, house: 0, balance: 3000)).to eq([3000, 0])
    expect(correction.call(wallbox: 5600, house: 0, balance: -50)).to eq([0, 0])
  end
end
