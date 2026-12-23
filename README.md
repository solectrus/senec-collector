[![Continuous integration](https://github.com/solectrus/senec-collector/actions/workflows/push.yml/badge.svg)](https://github.com/solectrus/senec-collector/actions/workflows/push.yml)
[![Maintainability](https://qlty.sh/badges/a2bc59ed-322a-44cb-b655-1efd73ef5c55/maintainability.svg)](https://qlty.sh/gh/solectrus/projects/senec-collector)
[![wakatime](https://wakatime.com/badge/user/697af4f5-617a-446d-ba58-407e7f3e0243/project/e8426066-7e79-40d8-8d8b-583dd965720a.svg)](https://wakatime.com/badge/user/697af4f5-617a-446d-ba58-407e7f3e0243/project/e8426066-7e79-40d8-8d8b-583dd965720a)
[![Code Coverage](https://qlty.sh/badges/a2bc59ed-322a-44cb-b655-1efd73ef5c55/coverage.svg)](https://qlty.sh/gh/solectrus/projects/senec-collector)

# SENEC collector

Collect data from SENEC Solar Battery Storage System and push it to InfluxDB 2

Allows accessing a local SENEC device (V2 + V3) as well as the SENEC cloud (V4).

## Requirements

Linux machine with Docker installed

Tested on:

- Raspberry Pi 4 Model B on Raspbian GNU/Linux 10 (buster) and 11 (bullseye) and 12 (bookworm)
- Synology NAS DS220+ on DSM 7.1+
- ... and lots of other Linux machines - if it runs Docker, it should work

## Getting started

0. Decide if you want to use the SENEC cloud or a local SENEC device. If you have a SENEC.Home 4, there is no choice - this device is cloud only.

   - SENEC cloud: You need to have an account at mein-senec.de (email + password + TOTP uri for MFA)
   - Local SENEC device: You need to have a SENEC device in your house that can be reached via LAN

1. Prepare a Linux box (Raspberry Pi, Synology NAS, ...) with Docker installed

2. Make sure your InfluxDB2 database is ready (not subject of this README)

3. Prepare an `.env` file (see `.env.example`)

4. Run the Docker container on your Linux box:

   ```bash
   docker compose up
   ```

The Docker image support multiple platforms: `linux/amd64`, `linux/arm64`, `linux/arm/v7`

## Grid meter

With the local adapter (`SENEC_ADAPTER=local`), the collector also reads the grid meter of the SENEC device. The grid meter measures at the connection of the house to the power grid. The collector writes these fields to InfluxDB:

- `grid_voltage_l1`, `grid_voltage_l2`, `grid_voltage_l3`: The voltage per phase in V. A phase that the meter does not measure has 0 V.
- `grid_frequency`: The frequency of the power grid in Hz

The SENEC cloud does not give these values. If you do not want them, add the four fields to `SENEC_IGNORE`. If all four are ignored, the collector does not ask the SENEC device for the grid meter.

## Wallbox power

SENEC gives only the apparent power of the wallbox, not the active power. Apparent power is voltage multiplied by current. Active power is the part that charges the car and that the electricity meter counts. The collector writes the value from SENEC to `wallbox_charge_power`. This applies to the local adapter and to the SENEC cloud.

The difference depends on the car and on the charging current. It is usually largest at a low current. In one installation, the value was 28% too high at 8 A per phase and correct at 22 kW.

The SENEC app has the same error. It adds up the apparent power and shows the result as charged energy in kWh. Thus, the app and the collector show almost the same value, but both values can be too high.

If `wallbox_charge_power` is too high, `house_power` is too low during the charge and can be 0. The values for the power grid (`grid_power_plus` and `grid_power_minus`) are not affected.

If you need the exact active power, install a separate meter in the supply line of the wallbox.

### Estimate the active power

With the local adapter, the collector can estimate the active power. Set `SENEC_WALLBOX_POWER_FACTORS` to a list of points. Each point has an apparent power in VA and a power factor (active power divided by apparent power):

```bash
SENEC_WALLBOX_POWER_FACTORS=4900:0.37,5200:0.48,5450:0.58,5500:0.77,5600:0.78,6000:0.89,6900:0.93,8200:0.89,10000:0.93,12000:1.00
```

The collector interpolates between two points. Below the first point and above the last point, it uses the factor of the nearest point. The points in this example come from one installation with a Renault Zoe. Another car has other factors.

The collector then writes two more fields. The original fields do not change:

- `wallbox_charge_power_corrected`: The estimated active power of the wallbox in W. It is never higher than the total consumption of house and wallbox.
- `house_power_corrected`: The total consumption minus the estimated active power of the wallbox, in W. If the car does not charge, this field is equal to `house_power`.

The collector does not know which car charges. If a different car charges, the estimate can be wrong.

When the battery of the car is almost full, the active power decreases much more than the apparent power. In this example, the four points below 5600 VA describe this part of the charge. Without such points, the estimate is too high at the end of a full charge.

### Find the power factors

If InfluxDB contains charges from the past, the command `wallbox:curve` suggests a value for `SENEC_WALLBOX_POWER_FACTORS`:

```bash
docker compose run --rm senec-collector wallbox:curve
```

The command compares the power of the wallbox with the total consumption before, during and after each charge. It only reads from InfluxDB. It does not send requests to the SENEC device, so the collector can continue to run.

With fewer than 100 charges, the result is a rough estimate. If you changed the car, use only the charges of the new car. For example, add `--from 2024-01-31`.

Without charges from the past, you can calculate a factor at the end of a charge:

1. Calculate the total consumption immediately before and after the end: `inverter_power + grid_power_plus - grid_power_minus + bat_power_minus - bat_power_plus`.
2. Subtract the second result from the first result. The difference is the active power.
3. Divide the active power by the `wallbox_charge_power` before the end.

### Correct the past

The collector writes the two corrected fields only for new data. The command `wallbox:backfill` calculates them for the past. It uses the value of `SENEC_WALLBOX_POWER_FACTORS`.

1. Make a backup of InfluxDB.
2. Start the command without `--write`. It shows the energy per year before and after the correction, and writes nothing:

   ```bash
   docker compose run --rm senec-collector wallbox:backfill
   ```

3. If the result is correct, write the fields:

   ```bash
   docker compose run --rm senec-collector wallbox:backfill --write
   ```

The command never changes the original fields. You can repeat it, for example with a better curve. It then overwrites the corrected fields. If the power of the wallbox or a field for the total consumption is missing during a charge, the command does not write the corrected fields. The column `incomplete` shows the number of these samples. If `SENEC_IGNORE` contains `wallbox_charge_power`, the command skips all samples without this field, because it cannot know if the car charges. If the command stops, it shows the day to continue from. To process only some days, add `--from 2024-01-31` or `--to 2024-12-31`.

Until about the beginning of 2022, SENEC limited the power of the wallbox to the total consumption. The command finds these values. It then uses the consumption of the house before and after the charge.

### Access to InfluxDB

Both commands read from InfluxDB, but the collector itself only writes. If a command stops with status 401, 403 or 404, the token cannot read. If the collector writes to a different service, for example the Ingest service of SOLECTRUS, the commands need the address of InfluxDB. You can set other values for one command:

```bash
docker compose run --rm -e INFLUX_HOST=influxdb.example.com -e INFLUX_TOKEN=my-token senec-collector wallbox:curve
```

`wallbox:curve` needs a token that can read. `wallbox:backfill --write` needs a token that can read and write.

## License

Copyright (c) 2020-2026 Georg Ledermann, released under the MIT License
