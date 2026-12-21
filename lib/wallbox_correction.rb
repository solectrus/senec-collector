# SENEC reports the apparent power of the wallbox and subtracts it from the
# house power. This estimates the active power and calculates the house power
# again. All values in W, `balance` is the total consumption of house and wallbox.
class WallboxCorrection
  def self.balance(inverter_power:, grid_power_plus:, grid_power_minus:, bat_power_plus:, bat_power_minus:)
    inverter_power + grid_power_plus - grid_power_minus + bat_power_minus - bat_power_plus
  end

  def initialize(curve)
    @curve = curve
  end

  # Returns the corrected power of [wallbox, house]
  def call(wallbox:, house:, balance:)
    return [0, house] unless wallbox.positive?

    # The wallbox cannot draw more than what is available. SENEC cuts the house
    # power off at 0, so it must come from the balance.
    available = [balance, 0].max
    active = @curve.active_power(wallbox).round.clamp(0, available)

    [active, available - active]
  end
end
