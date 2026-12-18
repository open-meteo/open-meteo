# API middleware

The forecast API builds a dependency graph for one window of locations at a time.
Readers register inputs with `getPrepared(..., in: batch)`. The writer calls
`try await batch.prepare()` once per window, then `try await plan.get()` as it
needs each output.

## Request requirements

- **Check cost before expensive work.** [ForecastRequestPlan](../Sources/App/Controllers/ForecastRequestPlan.swift)
  estimates [query cost](api-rate-limiting.md) before DEM lookups and per-location
  reader setup. With 2 units left, a 3-point request already exceeds the free
  quota at the minimum of 1 unit per point. Admission checks available quota
  without reserving it.
- **Bound preparation.** [ForecastStream](../Sources/App/Helper/Writer/ForecastStream.swift)
  limits live graphs to `PREFETCH_LOOK_AHEAD` locations. With the default of
  `3`, a 1,000-location request prepares locations `0..<3` before streaming,
  then `3..<6` after releasing the first window. Setting `0` prepares one
  location on demand and disables cross-window reuse. Model setup still happens
  up front.
- **Schedule spatial reads before building graphs.** [SpatialSchedule](../Sources/App/Helper/Reader/SpatialSchedule.swift)
  indexes selected grid cells across the request. It starts with each domain's
  usual chunk dimensions and adjusts when an OM file uses another layout.
  With look-ahead `3`, locations 1 and 100 in the same chunk can share a
  rectangle read. Location 100's graph is still built in its own window.

## Preparing a window

One task owns the [ReadBatch](../Sources/App/Helper/Reader/ReadBatch.swift).
Keep mutable planning state in the batch so two batches can use the same
`GenericReader` independently.

1. **Register all sections together.** `MultiDomainsReader.prepare` builds the
   requested columns. Derived variables must capture their prepared inputs
   and defer evaluation. For example, wind speed and direction can both
   depend on the same `u` and `v` components.
2. **Merge compatible calculations.** `HourlyPreparation` combines aligned
   ranges before expanding `DerivedMapping`. For a daily mean over `0..<24`,
   hourly output over `6..<12` and a current sample at hour `9`, one hourly
   wind-speed calculation can serve all three. A 15-minute current sample
   needs its own calculation. Window-sensitive mixers require identical ranges.
3. **Share native reads.** `GenericReader` translates requests to model timesteps.
   `GenericReaderCached.ReaderPreparation` merges overlapping or adjacent ranges
   for the same reader, variable, member selection and previous day. For example,
   `0..<6` and `4..<10` become `0..<10`. Retain decoded values for reuse and
   release single-use results after consumption.
4. **Group points by file chunk.** `SpatialReadPlanner` prepares one bounding
   rectangle per occupied chunk. With `4 × 4` chunks, points `(1, 1)` and
   `(3, 2)` share a read while `(4, 2)` starts another. Recheck the layout
   for each file and return points in request order. Later windows reuse
   decoded floats only for matching sources, runs, native time ranges, members
   and file layouts. Release the rectangle at its last scheduled location.
   The default budget is 8 MiB of floats and 4,096 rectangles per response.
   When either limit is reached, read the current window's rectangle instead.

   **TODO:** Extend `OmFileReader.readPrepared` to accept arbitrary points within
   one spatial chunk. For example, decode the chunk once and return only
   `(1, 1)` and `(3, 2)` in request order, skipping the other four cells in
   their bounding rectangle.

## Execution and output

- **Limit I/O across the response.** OM `readPrepared` plans defer decoding
  until first use. File preparation and decoding share eight slots. If six
  opens are running, at most two decodes can run alongside them. Lazy fallback
  readers open only when higher-priority data has gaps.
- **Request one series or all members.** Use `.none` for a scalar forecast
  or `.all(10)` for a ten-member ensemble. Expand separate member files only
  at the native read stage. Writers split members after evaluation.
- **Keep time contiguous.** [ProcessedData](../Sources/App/Helper/Reader/ProcessedData.swift)
  stores flat floats in `[location, member, time]` order. With shape
  `[2, 3, 4]`, `series(location: 1, member: 0)` spans `data[12..<16]`.
  Rectangular windows also support absolute `x/y` coordinates. Preserve
  missing values as `NaN` through unit conversion.
- **Release graphs in output order.** JSON and FlatBuffers finish one location
  at a time. CSV and XLSX write each section across all locations. With five
  locations and a window of three, an hourly and daily CSV uses two passes.
  This bounds memory but can repeat reads between sections.
