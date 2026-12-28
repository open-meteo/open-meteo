# Forecast, filesystem and solar benchmarks

Run from the repository root with the [Swift Benchmark package](https://github.com/ordo-one/benchmark).

```sh
ENABLE_BENCHMARKS=1 swift package --allow-network-connections all --allow-writing-to-directory .build/forecast-static benchmark --target Forecast --no-progress
```

The plugin builds in release mode by default. The `best_match` cases download missing static files from public Open-Meteo S3 during setup. Once cached, omit both `--allow-*` options for offline runs. Other workloads use local synthetic fixtures. SwiftPM resolves the optional benchmark dependencies when enabled.

## Workloads

`Berlin.ecmwf_ifs025.hourly` measures the reader portion of this request.

```text
/v1/forecast?latitude=52.52&longitude=13.41&hourly=temperature_2m,relative_humidity_2m,dew_point_2m&models=ecmwf_ifs025&start_date=2023-06-01&end_date=2023-06-07
```

| Benchmark | One measured iteration |
|---|---|
| `Berlin.ecmwf_ifs025.hourly` | One forecast for the three variables above |
| `Berlin.best_match.construction` | Construct hourly and daily readers for Berlin (52.52, 13.41), with ICON-D2 RUC first |
| `NewYork.best_match.construction` | Construct hourly and daily readers for New York (40.7128, -74.0060), with HRRR first |
| `Forecast.distributed100` | 100 locations on a global 10 × 10 grid, read sequentially |
| `Forecast.nearby100` | 100 neighbouring IFS cells near Berlin, read sequentially |
| `Forecast.concurrent32` | 32 independent reader tasks for the first 32 distributed locations |
| `Forecast.derived` | Berlin plus wind speed, wind direction, apparent temperature, wet-bulb temperature and vapour pressure deficit |
| `Forecast.daily` | Seven UTC days of Berlin temperature minima, maxima and means plus daily precipitation totals |
| `Forecast.dni15min` | 96 quarter-hourly values of direct normal irradiance (DNI) for Berlin from three-hourly IFS 0.25° shortwave radiation |
| `Reader.concurrentSameChunk` | 32 tasks reading the same eight three-hour temperature values from one Berlin chunk with one `GenericReader` per task |
| `Reader.resolveFields` | Resolve four surface, pressure and height keys against GFS download, NBM pressure and ECMWF seasonal upper-level schemas (12 lookups, five matches) |
| `OmFileSplitter.read` | One Berlin temperature series across two files at the native three-hour resolution, without prefetch or derivation |
| `Filesystem.typedLookup` | Resolve the cached temperature chunk using a typed weather variable and check its dimension count |
| `Filesystem.cachedLookup` | Resolve one cached OM reader using an unknown directory name for chunk 1500 and check its dimension count |
| `Filesystem.uncachedLookup` | Reopen chunk 1500 from the local directory, build the OM reader and check its dimension count |
| `Filesystem.remoteCachedLookup` | Resolve a ready remote payload and check the OM reader's dimension count |
| `Filesystem.remoteUncachedLookup` | Build a fresh remote OM reader from cached blocks and check its dimension count |
| `Filesystem.concurrentLookup` | Run 32 tasks, each resolving a cached reader in a different variable directory |
| `Filesystem.listObjectsXML` | Build the S3 ListObjectsV2 XML response for 1,000 local chunks with cached sizes and modification times |
| `Solar.interpolate` | Interpolate 24 hourly shortwave radiation averages into 96 quarter-hour values |
| `Solar.inPlace` | Fill 72 missing quarter-hours in a fresh 96-value buffer using the same 24 hourly averages |
| `Solar.inPlace1024` | Interpolate 1,024 grid cells in a single call, filling 73,728 missing quarter-hours |

Run both construction cases with `--filter '.*best_match.*'`. Each iteration calls `MultiDomains.best_match.getReaders` with land selection, unspecified elevation and 15-minute data disabled. Setup verifies eight top-level hourly readers in Berlin or six in New York plus a daily reader in each city. Timing includes reader creation and release with warmed caches. It excludes downloads, HTTP handling, DEM lookup, prefetching and forecast reads.

Together the two cases cache five native ICON grids and 18 model elevation files in `.build/forecast-static/` (about 140 MiB total). Setup links the required files into the temporary data directory. Cleanup removes the links and leaves the cached files for subsequent runs. To refresh a file, remove its cached copy before running the benchmark. The native ICON-EU ensemble publishes only its grid and metadata.

The forecast fixtures use the global IFS grid, OM compression and two files per variable and date range. Each file has the regular chunk writer’s two scalar children, `forecast_reference_time` and `forecast_last_valid_time`. Both chunks share the same seven-day run. The run starts at 00:00 UTC on 1 June 2023 (26 June 2026 for the solar forecast). The final three-hourly step is at 21:00 UTC on day seven. Only the spatial chunks touched by the queries have payloads. The 18 temporary files contain fixed daily cycles of temperature, interval extrema, precipitation, humidity, wind components and shortwave radiation. Setup checks all requested series for finite values and verifies the midnight temperature, humidity and derived dew point. Each forecast creates fresh readers while the file system and OS caches stay warm. HTTP, parameter parsing, DEM elevation lookup and response formatting are excluded.

The local filesystem fixtures use hard links to a single temperature file. Each path has its own cache entry. Setup opens the readers or warms the directory metadata before timing. The local cases include the typed directory lookup. Both remote cases start with a resolved S3 file handle and measure payload access directly. They seed and verify a temporary 4 MiB block cache with the same file and use no network endpoints. All lookup cases skip weather data decompression.

The uncached cases evict one reader before each sample, outside the measured interval. Local eviction also closes the descriptor. Directory listings, OS pages and remote blocks stay warm, so the results measure reader initialization without network or cold disk latency. Each sample measures one lookup and fails if eviction or the dimension check fails. Run both cases with `--filter 'Filesystem[.](uncached|remoteUncached)Lookup.*'`.

Daily setup verifies each day against 9 °C minimum, 24 °C maximum, 16.25 °C mean and 3 mm precipitation. The same-chunk case checks all 32 results against the native input series. It bypasses the per-request forecast cache so each task reaches the OM reader.

`Forecast.dni15min` reads the IFS grid point at 52.5° N, 13.5° E for 26 June 2026 UTC. Its input comes from the Berlin shortwave test reference, aggregated into backward three-hour averages ending at 00, 03, …, 21 UTC. Rounded to IFS storage precision, the values are 0, 0, 151, 567, 831, 725, 340 and 24 W/m². The cycle repeats for interpolation padding. The reader interpolates to 15 minutes and derives direct horizontal radiation and DNI. Each output covers the 15 minutes ending at its timestamp. This case includes OM reads and uses synthetic IFS files.

The solar benchmarks hardcode the 24 hourly shortwave means from `ZensunTests.berlinShortwaveRadiationRoundTrip` for 26 June 2026. Setup checks nighttime and noon values and daily energy before timing. The in-place benchmark restores gaps before timing each iteration. The 32 × 32 tile uses the same hardcoded radiation at each point with 0.01° grid spacing. Setup validates each cell. All solar cases run without files.

Each workload runs twice, with ten warm-up samples per pass. To run only the solar cases, append `--filter 'Solar.*'` to the command above.

- The timing pass collects CPU time, wall time, available instruction counts and macOS CPU cycles for up to three seconds or 10,000 samples. Each sample of `Reader.resolveFields`, `Filesystem.typedLookup`, `Filesystem.cachedLookup`, `Filesystem.remoteCachedLookup`, `OmFileSplitter.read`, `Solar.interpolate` and `Solar.inPlace` runs 1,000 operations to amortize clock and counter overhead. Swift Benchmark reports per-operation costs by default. Longer workloads run once per sample.
- The `.diagnostics` pass measures allocations, allocated bytes, peak resident memory, ARC and syscalls for up to one second or 1,000 samples. Each sample runs one operation. This keeps ARC hooks and syscall collection out of the timing pass.

Use `--skip '.*[.]diagnostics'` for timing only or `--filter '.*[.]diagnostics'` for diagnostics only. Regenerate baselines created before the passes were separated. Older baselines lack the diagnostic workload names and include instrumentation overhead in their timings.

Compare median CPU cycles on macOS, instructions where available, CPU time and allocated bytes per iteration. Process counters include other threads. Peak resident memory covers the whole process and can include setup. Use the same hardware and toolchain for comparisons.

Each case reports Swift ARC object allocations, retains, releases and the absolute imbalance between allocations plus retains and releases.

On macOS the syscall counter combines Unix and Mach calls. Linux reports read and write syscalls separately. Accessing a memory-mapped page can load file data without issuing a read syscall.

## Compare changes

```sh
export ENABLE_BENCHMARKS=1
swift package --allow-writing-to-package-directory benchmark baseline update before --target Forecast
# After editing the reader
swift package benchmark baseline compare before --target Forecast
```

For a call tree on macOS, build with `ENABLE_BENCHMARKS=1 swift build -c release --product Forecast` and launch `.build/release/Forecast` in Instruments with Time Profiler. Select the repeated calls to `ForecastBenchmarkQuery.read()` to exclude fixture generation.

## Optional CI check

Add the `benchmark` label to a pull request to run **Forecast benchmark**. Subsequent pushes rerun the job while the label is present. For a manual run, select the candidate branch under **Actions → Forecast benchmark → Run workflow** and enter the base branch, tag or commit (default `main`). Both revisions must contain the Forecast benchmark.

The job measures the base and candidate sequentially on the same Linux runner. The Actions overview and PR comment combine the two passes into one row per workload. The ARC objects column counts Swift object allocations separately from total heap allocations. Retains and releases show reference-counting activity. The overview omits columns with no comparable data and shows the absolute change from a zero baseline, such as `0 → 3`. Baselines last only for that job.

For pull requests from this repository, CI updates one benchmark comment with the median percentage changes and a link to the full report, even when a regression fails the check. Negative percentages indicate lower cost. A dash means the metric was unavailable. Fork PRs, Dependabot runs and manual runs use the Actions summary only.

| Median per iteration | Allowed increase |
|---|---:|
| Instructions, when available | 3% |
| Allocation count | 10% |
| Allocated bytes | 5% |
| CPU time | 15% |

The candidate's thresholds apply. Wall time, peak resident memory, syscall counts and ARC metrics are informational. A regression fails the optional job. Check CPU-only regressions with a rerun because hosted runner load varies.
