# Solar radiation and interpolation

Open-Meteo reports solar irradiance in W/m². By default, each value represents the average irradiance over the interval ending at the reported timestamp. For hourly data, `shortwave_radiation` at 09:00 covers 08:00 to 09:00. The corresponding `shortwave_radiation_instant` estimates irradiance at 09:00.

**Use [backwards averages](#backwards-averages-and-instantaneous-values) for [photovoltaic (PV) energy calculations](#pv-energy-calculations).** A backwards average accounts for changes in irradiance throughout the interval. An instantaneous value describes conditions at a single point in time and is suitable for comparison with a measurement taken at that time.

## Open-Meteo variables

Use the following identifiers in `hourly` and `minutely_15` requests. To request instantaneous values, append `_instant` to the identifier, as in `direct_normal_irradiance_instant`. Availability depends on the model.

| Open-Meteo identifier | Common names | Definition |
| --- | --- | --- |
| `shortwave_radiation` | GHI, global horizontal irradiance | Sum of direct and diffuse irradiance on a horizontal surface. |
| `direct_radiation` | BHI, beam horizontal irradiance, direct horizontal irradiance | The direct solar beam projected onto a horizontal surface. |
| `diffuse_radiation` | DHI, diffuse horizontal irradiance | Diffuse sky irradiance on a horizontal surface. |
| `direct_normal_irradiance` | DNI, direct normal or beam normal irradiance | Direct sunlight on a surface perpendicular to the sun's rays. |
| `global_tilted_irradiance` | GTI, plane-of-array (POA) irradiance | Direct, sky diffuse and ground-reflected irradiance on the front of the array. |
| `shortwave_radiation_clear_sky` | Clear-sky shortwave radiation | Surface irradiance under cloud-free conditions. The flux convention depends on the source. |
| `terrestrial_radiation` | Extraterrestrial horizontal irradiance, top-of-atmosphere (TOA) solar irradiance | Incoming sunlight on a horizontal plane above the atmosphere. |

### Irradiance components

As the sun approaches the horizon, the same direct beam spreads over a larger area on a horizontal surface. This reduces beam horizontal irradiance (BHI). Direct normal irradiance (DNI) measures the beam on a surface perpendicular to the sun's rays, so it excludes this geometric effect.

![A flat sensor receives the direct beam (BHI) and diffuse sky light (DHI). A sun-facing sensor measures DNI. A tilted panel receives direct, diffuse and reflected light (GTI).](solar-radiation/solar-variables.svg)

Global horizontal irradiance combines the direct beam and diffuse radiation from the sky, so **GHI = BHI + DHI**. When the sun is above the horizon, the solar elevation α determines how much of the direct beam reaches a horizontal surface. For instantaneous values, **DNI = BHI / sin(α)**.

Solar elevation changes throughout the averaging interval. Near sunrise, dividing the backwards average of BHI by the sine of the solar elevation at the reported timestamp can underestimate DNI. Near sunset, the same calculation can overestimate it. For backwards averages, use `direct_normal_irradiance` directly. Open-Meteo accounts for changes in solar elevation and [limits DNI near the horizon](#irradiance-calculations).

The Berlin charts use Central European Summer Time (CEST, UTC+2).

![Hourly sunlight in Berlin. At 09:00, direct horizontal radiation of 318 W/m² plus diffuse radiation of 111 W/m² gives GHI of 429 W/m². DNI is 627 W/m².](solar-radiation/solar-components.svg)

For the hour ending at 09:00 CEST, BHI averaged 318 W/m² and DHI averaged 111 W/m². Together they account for the full 429 W/m² of GHI. DNI averaged 627 W/m² because its reference surface faced the sun. Adding DNI to GHI would count the direct beam twice.

### Daylight and sunshine duration

Cloud cover affects the duration of bright sunshine but leaves the duration of daylight unchanged. Open-Meteo reports `is_day` as 1 during daylight and 0 at night. The daily fields `sunrise` and `sunset` give the local times of these events, and `daylight_duration` gives the total daylight in seconds. The field `sunshine_duration` estimates the number of seconds during which DNI exceeds approximately 120 W/m².

## Variable and data source selection

The appropriate variable depends on the orientation of the receiving surface and whether the application calculates irradiance on that surface.

| Application | Recommended input |
| --- | --- |
| Rooftop PV or flat-plate solar thermal | Use backwards averages of GTI for the panel or collector orientation. |
| PV software that models panel orientation | Supply backwards averages of GHI, DNI and DHI. |
| Concentrating solar thermal | Use DNI because the concentrator focuses the direct beam. |
| Weather station comparison | Use GHI for a horizontal pyranometer and DNI for a sun-tracking pyrheliometer. Match the sensor's averaging interval. |
| Agriculture | Use GHI for incoming solar energy. Crop models that require photosynthetically active radiation (PAR) need a separate conversion. |
| Buildings | Use GTI for each roof or facade. Supply GHI, DNI and DHI if the simulator calculates surface irradiance. |

### Data availability and forecast lead time

For long-term solar resource assessments, [SARAH-3](https://open-meteo.com/en/docs/satellite-radiation-api) provides a satellite record dating back to 1983 in covered regions. Open-Meteo [corrects for the acquisition time of each pixel](#satellite-scan-timing-and-interval-averaging) before calculating backwards averages.

Satellite data becomes available only after each scan has been processed. DWD SIS (Meteosat Third Generation) covers Europe and Africa, and [NOAA/NASA GOES-19](https://science.nasa.gov/mission/goes/) covers the Americas. Both provide 10-minute scans through the [Satellite Radiation API](https://open-meteo.com/en/docs/satellite-radiation-api) with a typical delay of 20 minutes. LSA SAF data typically arrives about two hours after acquisition. Use a [weather forecast](https://open-meteo.com/en/docs) for the period after the latest available scan.

The [Historical Forecast API](https://open-meteo.com/en/docs/historical-forecast-api) combines the first hours of successive model runs. For applications such as day-ahead scheduling, forecast accuracy depends on how far in advance the forecast was issued. Use [Single Runs](https://open-meteo.com/en/docs/single-runs-api) to evaluate the forecast available at the time of the decision.

## Temporal resolution

Most weather models provide hourly irradiance. Selected models covering parts of Central Europe and North America also provide native 15-minute values. When a model provides only hourly data, Open-Meteo [interpolates the hourly values](#interpolation) for `minutely_15` requests. The resulting series follows changes in solar elevation, but it cannot resolve cloud variations absent from the hourly data.

At longer forecast lead times, some models switch from hourly output to 3-hour and later 6-hour intervals. To maintain hourly coverage, Open-Meteo uses solar geometry and the clearness index to distribute irradiance across the hours within each interval.

### Backwards averages and instantaneous values

When irradiance increases throughout an hour, the instantaneous value at the end of the hour exceeds the backwards average. When irradiance decreases, the instantaneous value falls below the average. Each bar in the chart represents a backwards average. The dot at its right edge represents the instantaneous value at the reported hour.

![Hourly GHI in Berlin on 26 June 2026. Instantaneous GHI exceeds the backwards average in the morning and falls below it in the evening.](solar-radiation/solar-intervals.svg)

In Berlin, GHI averaged **429 W/m²** between 08:00 and 09:00 CEST and reached **503 W/m²** at 09:00. In the evening, GHI averaged **339 W/m²** between 18:00 and 19:00 and fell to **262 W/m²** at 19:00.

At 22:00, instantaneous GHI was zero because the sun had set. The backwards average still included radiation received before sunset. Using the instantaneous value for the entire hour would omit that energy.

## GTI and panel orientation

The tilt and azimuth of a panel determine how much direct, diffuse and ground-reflected radiation reaches its front surface. The [Forecast API](https://open-meteo.com/en/docs) uses both angles to calculate `global_tilted_irradiance`. Both settings default to 0°. For a fixed south-facing panel tilted 35° above horizontal, request `hourly=global_tilted_irradiance&tilt=35&azimuth=0`.

![A panel tilted 35° from horizontal faces south at azimuth 0°. East is −90°, west is +90° and north is ±180°.](solar-radiation/solar-orientation.svg)

**Tilt** measures the angle above horizontal. At `tilt=0`, the panel is horizontal and GTI equals GHI. At `tilt=90`, the panel is vertical.

**Azimuth** specifies the direction the panel faces. Open-Meteo measures `azimuth` from south (0°), with east at −90°, west at +90° and north at ±180°. To convert a clockwise compass bearing measured from north, subtract 180°.

**Tracking** allows either angle to follow the sun. Set `azimuth=nan` to vary the direction at a fixed tilt, or `tilt=nan` to vary the tilt at a fixed azimuth. Set both to `nan` for two-axis tracking.

### Example requests

Each link requests one day of hourly GTI in Berlin, with timestamps in UTC.

| Installation | Forecast API request |
| --- | --- |
| South-facing roof | [35° south](https://api.open-meteo.com/v1/forecast?latitude=52.52&longitude=13.42&hourly=global_tilted_irradiance&forecast_days=1&timezone=UTC&tilt=35&azimuth=0) |
| East–west roof | [20° east](https://api.open-meteo.com/v1/forecast?latitude=52.52&longitude=13.42&hourly=global_tilted_irradiance&forecast_days=1&timezone=UTC&tilt=20&azimuth=-90) and [20° west](https://api.open-meteo.com/v1/forecast?latitude=52.52&longitude=13.42&hourly=global_tilted_irradiance&forecast_days=1&timezone=UTC&tilt=20&azimuth=90) |
| Two-axis tracker | [Track tilt and azimuth](https://api.open-meteo.com/v1/forecast?latitude=52.52&longitude=13.42&hourly=global_tilted_irradiance&forecast_days=1&timezone=UTC&tilt=nan&azimuth=nan) |

On an east–west roof, the two sides receive peak irradiance at different times. Calculate power for each side using its own GTI and installed capacity, then add the two power estimates. If the two sides have equal areas, their average GTI gives the incident irradiance per square metre across the array.

## PV energy calculations

For an array with a known orientation, use `global_tilted_irradiance` to estimate the energy incident on the panels. If the PV model calculates plane-of-array irradiance internally, supply the GHI, DNI and DHI values it requires.

Irradiance measures power per unit area. To calculate the energy received per unit area, multiply each backwards average in W/m² by the interval duration in hours. Summing these contributions gives the total irradiation in Wh/m².

For example, an average GTI of 600 W/m² over 15 minutes corresponds to 150 Wh/m² of incident energy. At 20% efficiency, a 10 m² array would produce **0.30 kWh** before system losses. Module temperature, inverter efficiency and clipping can change throughout the day, so account for them at each time step.

### Unknown panel orientation or capacity

When the panel orientation is unknown, `shortwave_radiation` (GHI) provides a horizontal reference. Leaving `tilt` at its default of 0° gives the same result. To assess how orientation affects the estimate, compare GTI for several plausible configurations, such as the [east-, south- and west-facing examples](#example-requests).

If metered generation is available, compare each GTI profile with the measured production profile over several clear days. Dividing each profile by its daily total removes the effect of system size and makes differences in timing easier to identify. If neither installed capacity nor metered generation is available, report incident energy in kWh/m². Estimating electrical output in kWh requires information about the scale of the system.

### pvlib integration

[pvlib ModelChain](https://pvlib-python.readthedocs.io/en/stable/reference/generated/pvlib.modelchain.ModelChain.run_model.html) expects `ghi`, `dni` and `dhi`. Supply `shortwave_radiation`, `direct_normal_irradiance` and `diffuse_radiation`, respectively. The Open-Meteo field `direct_radiation` describes the horizontal projection of the beam, so it cannot be used directly as `dni`.

Both systems measure tilt from horizontal, but pvlib measures azimuth clockwise from north. For a fixed array, use `surface_tilt = tilt` and `surface_azimuth = (azimuth + 180) % 360`. A south-facing panel has an azimuth of 0° in Open-Meteo and 180° in pvlib.

Use timezone-aware timestamps. When [calculating solar position for backwards averages](https://pvlib-python.readthedocs.io/en/stable/gallery/irradiance-transposition/plot_interval_transposition_error.html), use the midpoint of the interval. For the hour ending at 10:00, calculate solar position at 09:30. Keep the original timestamps for energy accounting and use the reported time for instantaneous values.

## Irradiance calculations

Solar elevation changes continuously, even when atmospheric conditions remain stable. To account for this variation, Open-Meteo uses the Haurwitz clear-sky profile for GHI and the Meinel & Meinel profile for BHI. The [solar routines](../Sources/App/Helper/Solar/) calculate the average of each profile over the interval using three-point Gauss–Legendre integration. Dividing the reported irradiance by the corresponding clear-sky average gives the **clearness index**.

### Instantaneous irradiance

Changes in cloud cover can cause the clearness index to vary between successive intervals. To estimate instantaneous irradiance, Open-Meteo blends the indices from the current and following intervals and multiplies the result by the clear-sky profile at the reported time. The contribution from the following interval decreases as the sun approaches the horizon. If the following interval is unavailable, Open-Meteo uses only the current index.

When Open-Meteo derives diffuse irradiance from GHI and BHI, it subtracts BHI from GHI. If the result is negative, Open-Meteo sets diffuse irradiance to zero.

### Direct normal irradiance

For instantaneous DNI, Open-Meteo uses the solar elevation at the reported time. For backwards averages, it first estimates a constant direct beam during daylight. It divides the backwards average of BHI by the average of `max(cos(zenith), 0)` over the full interval. Time below the horizon contributes zero to the projection but still counts toward the interval duration.

Near sunrise and sunset, the sine of the solar elevation approaches zero. Dividing by such a small value can amplify even minor errors in direct horizontal irradiance into large errors in instantaneous DNI. To reduce this effect, Open-Meteo caps DNI at **110% of the Meinel clear-sky estimate** for solar elevations up to 10°. The cap gradually relaxes between 10° and 15° and no longer applies at 15° or above. Backwards averages account for the changing limit throughout the interval.

## Interpolation

Interpolating irradiance directly across sunrise or sunset can assign radiation to periods when the sun is below the horizon. Open-Meteo instead interpolates the clearness index and applies the clear-sky profile for each requested interval. The interpolation method depends on the source and the requested resolution.

| Application | Method |
| --- | --- |
| [Read-time resampling](../Sources/App/Helper/Interpolation.swift) | Open-Meteo uses bounded cubic Hermite interpolation between interval midpoints. Aggregating the results back to hourly values can produce small differences from the original backwards averages. |
| [Model gap filling](../Sources/App/Helper/InterpolationInplace.swift) | Open-Meteo uses quadratic Bézier interpolation and rescales the results to preserve source averages above 5 W/m² where physically possible. |
| [Satellite gap filling](../Sources/App/Helper/InterpolationInplace.swift) | Open-Meteo interpolates linearly between the clearness indices on either side of a gap. Existing backwards averages remain unchanged. |

Open-Meteo leaves gaps longer than 12 hours unfilled in both model and satellite data.

Near the horizon, the clear-sky irradiance can be too low to calculate a reliable clearness index. If this applies to all four source intervals during read-time resampling, Open-Meteo uses the averages from the overlapping intervals and limits the result to the extraterrestrial horizontal irradiance. Missing inputs remain missing.

## Satellite scan timing and interval averaging

Satellite instruments take several minutes to scan an image. Although the image has a single timestamp, the instrument observes different locations at different times. Near sunrise and sunset, irradiance can change substantially during a scan. Comparing an instantaneous satellite observation directly with a weather model’s backwards average can therefore make a timing difference appear to be a forecast error.

![A satellite scans the visible disk of Earth line by line. In this example, locations south of the highlighted line are observed earlier and those to the north are observed later.](solar-radiation/solar-satellite-scan.svg)

Open-Meteo uses the observation time and the changing position of the sun to [estimate the backwards average](../Sources/App/Helper/Solar/Zensun.swift) over the full reporting interval. An observation taken early in the interval can underestimate the average as the sun rises and overestimate it as the sun sets.

Open-Meteo applies this correction to **10-minute** data from DWD SIS, NOAA GOES-19 and the JMA/JAXA Himawari and MTG FCI products, **15-minute** data from EUMETSAT LSA SAF (MSG and IODC), and **30-minute** data from [SARAH-3](../Sources/App/EumetsatSarah/EumetsatSarahDownloader.swift).

### SARAH-3 example

Consider a scan that starts at 16:00 UTC on 20 March 2024. Assume the satellite observes **180 W/m²** of GHI over Windhoek, Namibia (22.55° S, 17.1° E), at 16:05 UTC. The sun is lower in the sky for the remaining 25 minutes, so less radiation reaches the horizontal surface. The estimated backwards average for 16:00–16:30 is **138.4 W/m²**, about 23% below the instantaneous value.

![SARAH-3 scan from 16:00 to 16:30 UTC. The observation at 16:05 gives 180 W/m². The backwards average reported at 16:30 is 138.4 W/m² for the full half hour.](solar-radiation/solar-scan-time.svg)

| Quantity | Value |
| --- | ---: |
| Instantaneous GHI at 16:05 UTC | 180 W/m² |
| Backwards average of GHI reported at 16:30 UTC | 180 × 0.76894 ≈ 138.4 W/m² |
| Horizontal irradiation over the half hour | 138.4 W/m² × 0.5 h = 69.2 Wh/m² |

The backwards average reported at 16:30 UTC covers 16:00–16:30. The corresponding `shortwave_radiation_instant` estimates irradiance at 16:30, so it can differ from the original satellite observation at 16:05.

To compare SARAH-3 with an hourly weather model, average the satellite values reported at 16:30 and 17:00 UTC. Both datasets then cover 16:00–17:00 UTC. For energy calculations, multiply each backwards average by 0.5 h and sum the results. Open-Meteo has already applied the scan correction, so no further timestamp adjustment is required.
