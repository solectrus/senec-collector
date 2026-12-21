module Wallbox
  module Stats
    module_function

    # share: 0..1, for example 0.5 for the median
    def quantile(values, share)
      sorted = values.sort
      position = (sorted.size - 1) * share
      low = sorted[position.floor]
      low + ((sorted[position.ceil] - low) * (position % 1))
    end

    def median(values) = quantile(values, 0.5)
  end
end
