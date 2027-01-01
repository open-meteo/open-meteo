# Remote Data Access

Open-Meteo can read weather data directly from a remote backend instead of downloading complete datasets in advance. Set `REMOTE_DATA_DIRECTORY` to enable this cloud-native mode.

For Docker and Ubuntu installation instructions, see [Getting Started](./getting-started.md).

## Configuration

For the public Open-Meteo data distribution, use:

```ini
REMOTE_DATA_DIRECTORY=https://openmeteo.s3.amazonaws.com/data/
CACHE_SIZE=8GB
```

Pass these settings as container environment variables or add them to `/etc/default/openmeteo-api.env` for the Ubuntu package. Restart the service after changing settings.

The backend must support S3 directory listings and HTTP range requests. Remote directory URLs must end in `/data/`. You can also use your own [synchronized Open-Meteo servers](./sync-command.md).

## Combining local files and remote data

Open-Meteo keeps separate local and S3 inventories. A time-series request reads the available local files first. If they cover the request, the read needs no S3 listing. When files are missing, remote archives or chunks can fill the gaps without overwriting local results.

If a variable has local chunks, the last local chunk sets the forecast cutoff. Later remote chunks cannot extend it. For example, with local chunks 1 and 3, S3 can supply chunk 2 while chunk 4 stays unavailable. A variable with no local files can be read entirely from S3.

## Local Cache

Remote reads fetch the required portions of compressed OM files and store them in a local block cache. Repeated requests reuse cached blocks. Concurrent readers share outstanding fetches, and adjacent queued blocks can be merged into larger reads within an 8 MiB range.

The cache uses a memory-mapped file with least-recently-used eviction. Keep its storage on a persistent volume to retain cached data across restarts. A larger cache helps workloads that access many models, variables, or historical periods.

| Environment variable | Description | Default |
|---|---|---|
| `REMOTE_DATA_DIRECTORY` | Remote data URL ending in `/data/`. See [Multiple Endpoints](#multiple-endpoints) for configuring more than one backend. | Unset; remote access disabled |
| `DATA_DIRECTORY` | Local weather-data directory. Must end with `/`. | `./data/` |
| `CACHE_FILE` | Path to the remote block-cache file. | `cache.bin` inside `DATA_DIRECTORY` |
| `CACHE_SIZE` | Size of the cache file, including block metadata. | `10GB` |
| `BLOCK_SIZE` | Size of each cached data block. | `64KB` |

## Fetch Concurrency and Queueing

The fetch limit applies across the shared cache coordinator. Once all concurrent fetch slots are occupied, additional jobs queue. Queue limits count backend jobs, which may contain multiple blocks and serve multiple readers.

Queued jobs are ordered by scheduling deadline. Demand reads normally take precedence over newly queued prefetches and preloads; older background work can move ahead as its deadline passes. These deadlines control ordering, not request timeouts. A full queue rejects new jobs, while readers can still share or merge into existing work.

| Environment variable | Description | Default |
|---|---|---|
| `REMOTE_DATA_MAX_CONCURRENT_FETCHES` | Number of concurrent backend fetches. | `12` |
| `REMOTE_DATA_MAX_PENDING_FETCHES` | Maximum number of queued fetches. | `65536` |
| `REMOTE_DATA_HTTP_CONNECTIONS` | HTTP/1.1 connection-pool soft limit per remote backend host. | `16` |

The shared HTTP/1.1 pool also handles listings and metadata requests, so allow headroom above `REMOTE_DATA_MAX_CONCURRENT_FETCHES`. S3 health checks use the default HTTP client pool.

## API Prefetching and Modified-File Preloading

Prefetching prepares blocks for active API requests. Preloading warms the cache after a remote file is modified.

Multi-location API requests can prefetch upcoming locations while producing the current location's response. This lets backend reads overlap with response generation.

When inventory refreshes detect a changed file, Open-Meteo loads its new metadata and preloads frequently read regions from the previous revision. While preloading runs, reads first try the new revision using cached blocks only. A cache miss retries the operation with the old revision; if that revision also misses and reports a modification, the new revision can fetch on demand. Once preloading finishes, reads use the new revision normally. Cached data from the old revision remains available to existing readers. Its blocks are marked for deletion when the old reader's final reference is released.

Inventory preloading is optional. It is skipped when estimated queue occupancy after adding the preload would exceed `REMOTE_DATA_PRELOAD_QUEUE_PERCENT` (50% by default). The estimate assumes uncached ranges; this threshold does not replace the overall queue limit.

| Environment variable | Description | Default |
|---|---|---|
| `REMOTE_DATA_PRELOAD_MAX_AGE_SECONDS` | Only preload blocks accessed within this many seconds. Set to `0` to disable inventory preloading. | `900` (15 minutes) |
| `REMOTE_DATA_PRELOAD_MINIMUM_READS` | Preload all age-eligible blocks accessed at least this many times. | `16` |
| `REMOTE_DATA_PRELOAD_QUEUE_PERCENT` | Maximum estimated pending-queue occupancy after admitting a preload, as an integer from `0` to `100`. Rounded down to whole jobs. `0` allows only jobs that can start immediately; `100` allows the full queue. | `50` |
| `REMOTE_DATA_PRELOAD_DEADLINE_SECONDS` | Target maximum time an old file may be used while its replacement preloads. Sets the scheduling deadline for inventory preloads; it is not an enforced cutoff or request timeout, so the old file may remain in use longer if preloading has not finished. Set to `0` for an immediate scheduling deadline. | `600` (10 minutes) |
| `PREFETCH_LOOK_AHEAD` | Number of locations prefetched ahead for multi-location API requests. Set to `0` to disable location prefetching. When unset, remote backends default to `3` and local-only deployments default to `3` for low-weight queries (`weight < 10`) and `0` for heavier multi-location requests. | `3` (remote) / `3` if `weight < 10` else `0` (local) |

The concurrent-fetch, pending-fetch, and HTTP-connection limits must be positive integers. The preload minimum access count must be between `0` and `32767`, matching the 15-bit counter (bit 0 is reserved for the modification flag). The preload maximum age, deadline offset, and location look-ahead must be non-negative integers and may be zero. Set the maximum age to `0` to disable inventory preloading.

## Multiple Endpoints

Multiple endpoints can be separated by commas in `REMOTE_DATA_DIRECTORY`:

```ini
REMOTE_DATA_DIRECTORY=https://backend-1.example.com/data/,https://backend-2.example.com/data/
```

Requests are distributed by object name, so all endpoints should serve the same dataset. Each URL must end in `/data/`. For setting up your own backends, see [Running Open-Meteo on Multiple Nodes](./sync-command.md).
