# Changelog

## [1.10.2](https://github.com/open-meteo/open-meteo/compare/1.10.1...1.10.2) (2027-01-02)


### Bug Fixes

* 30 minutes offset in ocean currents and tides in meteofrance ([#2516](https://github.com/open-meteo/open-meteo/issues/2516)) ([c0e0441](https://github.com/open-meteo/open-meteo/commit/c0e0441267bacce9f0dfcb5f18070957cfa6a1c1))
* blend wind directions along the shorter arc between models ([#2544](https://github.com/open-meteo/open-meteo/issues/2544)) ([e334423](https://github.com/open-meteo/open-meteo/commit/e334423045ff9a03b12dd2eec493cf8f926a380b))
* bump the github-actions group with 2 updates ([#2546](https://github.com/open-meteo/open-meteo/issues/2546)) ([393264a](https://github.com/open-meteo/open-meteo/commit/393264a1b7ac0a73565c0e0fdbef8a791a64c7ed))
* clamp negative precipitation from ECMWF ensemble deaccumulation ([#2521](https://github.com/open-meteo/open-meteo/issues/2521)) ([20d877d](https://github.com/open-meteo/open-meteo/commit/20d877d5e406d2b0c0f874959eab2d248bcf70bd))
* Fix ubuntu dpkg build and enable noble APT repo ([#2488](https://github.com/open-meteo/open-meteo/issues/2488)) ([3a46a03](https://github.com/open-meteo/open-meteo/commit/3a46a0361c4ff583866a9955832ee2f962e798ab))
* MeteoFrance marine grids are shifted by half a cell ([#2495](https://github.com/open-meteo/open-meteo/issues/2495)) ([3480201](https://github.com/open-meteo/open-meteo/commit/34802017f29d282a4bba93c608fc58a838c37f15))
* missing historical temperature daily min/max ([#2515](https://github.com/open-meteo/open-meteo/issues/2515)) ([20d2457](https://github.com/open-meteo/open-meteo/commit/20d2457bae30b5276425395fdb354e91ea113481))
* preserve missing cloud cover when all humidity levels are missing ([#2514](https://github.com/open-meteo/open-meteo/issues/2514)) ([c701920](https://github.com/open-meteo/open-meteo/commit/c701920d7244063032413e84e0b9e4dee145126c))
* Store CAMS PM10 as 32-bit integers to keep dust storm values ([#2507](https://github.com/open-meteo/open-meteo/issues/2507)) ([2ca3666](https://github.com/open-meteo/open-meteo/commit/2ca3666dcbbcacbcc88a60cb6cdaf1da2d42eb5d))
* use 2 m temperature for snowfall when NCEP reports a negative CPOFP ([#2519](https://github.com/open-meteo/open-meteo/issues/2519)) ([cb8253f](https://github.com/open-meteo/open-meteo/commit/cb8253f6b00bbf22edcbca460421ab85a434cae3))
* use hourly NBM precipitation over CONUS through hour 48 ([#2517](https://github.com/open-meteo/open-meteo/issues/2517)) ([4acc6e6](https://github.com/open-meteo/open-meteo/commit/4acc6e6dc5098f66ad164b5a600a50408c708eb9))
* use the higher of hourly and 24h SO2 for US AQI ([#2493](https://github.com/open-meteo/open-meteo/issues/2493)) ([3306f36](https://github.com/open-meteo/open-meteo/commit/3306f36cb498fc51f3890ab4d28b8b058d621ea0))


### Performance Improvements

* Add automated CI benchmarks ([#2497](https://github.com/open-meteo/open-meteo/issues/2497)) ([9085ad3](https://github.com/open-meteo/open-meteo/commit/9085ad33bfb52a8f3eba154e1439a5f1d02e9cfc))
* Decode GRIB messages directly to Float arrays without using double precision and skip bitmap ([#2545](https://github.com/open-meteo/open-meteo/issues/2545)) ([2f31216](https://github.com/open-meteo/open-meteo/commit/2f31216b66963a9620b63649fbefb292d772fede))
* fixed-type tree but separate local and remote file systems ([#2503](https://github.com/open-meteo/open-meteo/issues/2503)) ([27adf10](https://github.com/open-meteo/open-meteo/commit/27adf1082f1816f77ae11ad6fb5ed00fc0604f2f))
* solar interpolation and reader construction ([#2502](https://github.com/open-meteo/open-meteo/issues/2502)) ([6bf4270](https://github.com/open-meteo/open-meteo/commit/6bf4270f347982503b41a5aea45f268d9a14d0fb))
* update benchmark tests timings ([#2498](https://github.com/open-meteo/open-meteo/issues/2498)) ([a974c73](https://github.com/open-meteo/open-meteo/commit/a974c73816a1b690d3e457b94a36f4bd2a6d8bb1))

## [1.10.1](https://github.com/open-meteo/open-meteo/compare/1.10.0...1.10.1) (2026-12-22)


### Bug Fixes

* Noble build fails in release CI ([#2486](https://github.com/open-meteo/open-meteo/issues/2486)) ([0384161](https://github.com/open-meteo/open-meteo/commit/03841618b3d87285d6ce842dad0c0efd4ecca24c))

## [1.10.0](https://github.com/open-meteo/open-meteo/compare/1.9.0...1.10.0) (2026-12-22)


### Features

* **DNI calculation:** Use Meinel & Meinel (1976) direct-beam transmission ([#2437](https://github.com/open-meteo/open-meteo/issues/2437)) ([db3bc57](https://github.com/open-meteo/open-meteo/commit/db3bc577ba2095ce44054fab932e665c135b56fd))
* precipitation type for CHMI ALADIN ([#2457](https://github.com/open-meteo/open-meteo/issues/2457)) ([24977c9](https://github.com/open-meteo/open-meteo/commit/24977c9b2c4be30c61ca92c338c94b16c0541bec))
* Use Ubuntu Noble for Docker images ([#2485](https://github.com/open-meteo/open-meteo/issues/2485)) ([86fad4a](https://github.com/open-meteo/open-meteo/commit/86fad4a27bda7b3cedd0701438bedbb13c89c5d2))


### Bug Fixes

* bump the github-actions group with 4 updates ([#2482](https://github.com/open-meteo/open-meteo/issues/2482)) ([31588dd](https://github.com/open-meteo/open-meteo/commit/31588ddca019e867ef393728bb2b4bbac5af8b50))
* bump the swift-dependencies group across 1 directory with 13 updates ([#2483](https://github.com/open-meteo/open-meteo/issues/2483)) ([725910b](https://github.com/open-meteo/open-meteo/commit/725910bd03bc80d330dd198efd77c1edef6e942e))
* cams europe unit conversion ([#2439](https://github.com/open-meteo/open-meteo/issues/2439)) ([18c9926](https://github.com/open-meteo/open-meteo/commit/18c9926b0f4e6005eac4dee96d0ec90b9dd448d8))
* do not blend ECMWF precipitation type codes ([#2478](https://github.com/open-meteo/open-meteo/issues/2478)) ([89ceb0c](https://github.com/open-meteo/open-meteo/commit/89ceb0c10bd9c6f71c6fe55e85c56d4161185104))
* flacky test ([ffd6230](https://github.com/open-meteo/open-meteo/commit/ffd6230b977bcba595d9ef325a3eadbcf912700a))
* IFS elevation correction ([#2451](https://github.com/open-meteo/open-meteo/issues/2451)) ([6e40383](https://github.com/open-meteo/open-meteo/commit/6e403839f3cace763608afd4e960bfc749ac1230))
* Interpolation bounds at fraction 0 and 1 ([#2452](https://github.com/open-meteo/open-meteo/issues/2452)) ([1b3e088](https://github.com/open-meteo/open-meteo/commit/1b3e088ef66b3766d6726027100307dc20b6802a))
* keep NaN latent heat flux as missing evapotranspiration ([#2476](https://github.com/open-meteo/open-meteo/issues/2476)) ([1ec2834](https://github.com/open-meteo/open-meteo/commit/1ec2834596702a1e66661a972e90fb1dcb60db5f))
* keep the last frame in linear and linear-degrees time interpolation ([#2230](https://github.com/open-meteo/open-meteo/issues/2230)) ([1d6c031](https://github.com/open-meteo/open-meteo/commit/1d6c0312fe466daa8f3a4bda4dea485b5a1a7a96))


### Performance Improvements

* build OmFileIO and OmTime with cross-module optimisation ([#2459](https://github.com/open-meteo/open-meteo/issues/2459)) ([929aefb](https://github.com/open-meteo/open-meteo/commit/929aefbba844e9e8cb9c369669d45b3982e08e37))
* cheaper dictionary keys in the read path ([#2453](https://github.com/open-meteo/open-meteo/issues/2453)) ([6d3fdb1](https://github.com/open-meteo/open-meteo/commit/6d3fdb1223653376459bff56575b37b24880369e))
* concrete TimerangeDt iterator instead of AnyIterator ([#2448](https://github.com/open-meteo/open-meteo/issues/2448)) ([6a086a2](https://github.com/open-meteo/open-meteo/commit/6a086a29df138075ecdbef3b09b7d0ef4144a4aa))
* flush streamed responses in 16 KB steps ([#2458](https://github.com/open-meteo/open-meteo/issues/2458)) ([3e59b74](https://github.com/open-meteo/open-meteo/commit/3e59b74c7b340a476dc61713f742109163ef69f4))
* free cached reader data once a location is written ([#2450](https://github.com/open-meteo/open-meteo/issues/2450)) ([0ede551](https://github.com/open-meteo/open-meteo/commit/0ede551a94d002f544d768eb57f9dcfa3c48c065))
* more string fixes ([6408da6](https://github.com/open-meteo/open-meteo/commit/6408da638a814f2001ab832676a00bc889cee517))
* parse and hash level variable names without string round-trips ([#2445](https://github.com/open-meteo/open-meteo/issues/2445)) ([996e6bd](https://github.com/open-meteo/open-meteo/commit/996e6bdd98849accc6b4d15dc8bee81f155e1b86))
* replace range(of: with faster implementation ([#2467](https://github.com/open-meteo/open-meteo/issues/2467)) ([220b5f5](https://github.com/open-meteo/open-meteo/commit/220b5f5ba0bc57d9b793b7efd2c84997ce995176))
* Replace timestamp anyiterators ([#2462](https://github.com/open-meteo/open-meteo/issues/2462)) ([7cd5be0](https://github.com/open-meteo/open-meteo/commit/7cd5be08c3e48617adf1a9f46d7f648f1edbfbfb))

## [1.9.0](https://github.com/open-meteo/open-meteo/compare/1.8.0...1.9.0) (2026-12-14)


### Features

* add ifs01 deterministic and ensemble domains with buffered downloading for grib streams ([#2256](https://github.com/open-meteo/open-meteo/issues/2256)) ([136e196](https://github.com/open-meteo/open-meteo/commit/136e19679af2393a0106e04f201510aad910e33c))
* GOES-19 satellite shortwave radiation integration ([#2298](https://github.com/open-meteo/open-meteo/issues/2298)) ([c0d2f3e](https://github.com/open-meteo/open-meteo/commit/c0d2f3eac3650203a1bf4dc515d903642852afb0))
* open files on first read with the pread backend ([#2393](https://github.com/open-meteo/open-meteo/issues/2393)) ([8e990d1](https://github.com/open-meteo/open-meteo/commit/8e990d13dec24fe75010f8b74db8ec1a084ef571))
* optional support for a data directory on a network drive ([#2305](https://github.com/open-meteo/open-meteo/issues/2305)) ([7695bb5](https://github.com/open-meteo/open-meteo/commit/7695bb5c2fbcfa0824e2d1c05928852aad5f0fc7))
* **remote-data:** Keep access counts for block cache and limit preloading to a minimum access count ([#2421](https://github.com/open-meteo/open-meteo/issues/2421)) ([72b2d43](https://github.com/open-meteo/open-meteo/commit/72b2d43c31659aace30aeebefa9dbeffbbfa72e6))
* store forecast_reference_time and forecast_last_valid_time in om-files ([#2357](https://github.com/open-meteo/open-meteo/issues/2357)) ([2518fbf](https://github.com/open-meteo/open-meteo/commit/2518fbfb5eb15d97d59cc6559c4c3618ccc8338e))
* **sync-command:** Add pseudo domain "best_match" to simplify sync setups ([#2392](https://github.com/open-meteo/open-meteo/issues/2392)) ([93a5b66](https://github.com/open-meteo/open-meteo/commit/93a5b66c4f73fd498ebed72cdd1f9d68aece4127))
* **sync-command:** Sync command allows sharded S3 pools ([#2390](https://github.com/open-meteo/open-meteo/issues/2390)) ([74776ef](https://github.com/open-meteo/open-meteo/commit/74776ef8a5eabf1e5ab15efea3efd4b48b413a66))
* weathernext 3 ([#2310](https://github.com/open-meteo/open-meteo/issues/2310)) ([2e7e6a1](https://github.com/open-meteo/open-meteo/commit/2e7e6a121ffb5b253f3a9fd4b7c73e90eb13f94b))


### Bug Fixes

* add graupel to icon d2 snow and store hail for icon d2 ruc ([#2323](https://github.com/open-meteo/open-meteo/issues/2323)) ([be287f3](https://github.com/open-meteo/open-meteo/commit/be287f33a93152846f2ec58c5974d8f1bc205c80))
* Add metric om_file_remote_directory_update_running ([#2327](https://github.com/open-meteo/open-meteo/issues/2327)) ([b485547](https://github.com/open-meteo/open-meteo/commit/b485547236a73d528b721f448d5d19a1b6bd15c5))
* adjust RRFS download timing ([6c9a1bf](https://github.com/open-meteo/open-meteo/commit/6c9a1bfae064854b1640a70be6429f81e5ef0bff))
* allow libdispatch worker priority in API services ([#2340](https://github.com/open-meteo/open-meteo/issues/2340)) ([b6babd8](https://github.com/open-meteo/open-meteo/commit/b6babd831ee78456635cc2bec1e936af66d88184))
* Allow preload deadline of 10 minutes, allow 50% queue depth and make it configurable. ([#2325](https://github.com/open-meteo/open-meteo/issues/2325)) ([5ecf8d8](https://github.com/open-meteo/open-meteo/commit/5ecf8d8856efadd85dc1eb292d030ba6b862ba63))
* always allow HEAD / ([b4c2896](https://github.com/open-meteo/open-meteo/commit/b4c28960092caee3a1a45e9398f049262376f537))
* Always enable meta.json metadata api ([#2334](https://github.com/open-meteo/open-meteo/issues/2334)) ([cff3b2f](https://github.com/open-meteo/open-meteo/commit/cff3b2fa9a03bc7a442017410843f945864a7d21))
* avoid directory rescans after S3 uploads ([#2396](https://github.com/open-meteo/open-meteo/issues/2396)) ([f562334](https://github.com/open-meteo/open-meteo/commit/f562334e28342a9e923c1b619b274c24bede1cf6))
* bump aws-actions/configure-aws-credentials from 6.3.0 to 6.3.2 ([#2406](https://github.com/open-meteo/open-meteo/issues/2406)) ([2c76d17](https://github.com/open-meteo/open-meteo/commit/2c76d171ea5480af9d14dabf3c29ef454f763be5))
* bump getplumber/plumber from 0.7.23 to 0.7.29 ([#2432](https://github.com/open-meteo/open-meteo/issues/2432)) ([ec5710b](https://github.com/open-meteo/open-meteo/commit/ec5710b87c666596c021704ffdabe2121f978d41))
* bump googleapis/release-please-action from 5.0.0 to 5.0.1 ([#2433](https://github.com/open-meteo/open-meteo/issues/2433)) ([48d29d4](https://github.com/open-meteo/open-meteo/commit/48d29d4157abf475ff4a90c7fb5e6f9210698b60))
* bump the swift-dependencies group across 1 directory with 12 updates ([#2407](https://github.com/open-meteo/open-meteo/issues/2407)) ([8dca79c](https://github.com/open-meteo/open-meteo/commit/8dca79c2afb850b81e2d4746c4f534e1acc700d9))
* bump the swift-dependencies group across 1 directory with 15 updates ([#2311](https://github.com/open-meteo/open-meteo/issues/2311)) ([d9b5a06](https://github.com/open-meteo/open-meteo/commit/d9b5a067edbe6a48af51f859c72035475e44308f))
* bump the swift-dependencies group across 1 directory with 6 updates ([#2356](https://github.com/open-meteo/open-meteo/issues/2356)) ([130e2b9](https://github.com/open-meteo/open-meteo/commit/130e2b967ab8fc32176e305a94964faf721ded96))
* cds api retry for cams global greenhouse gases ([#2373](https://github.com/open-meteo/open-meteo/issues/2373)) ([f1f0528](https://github.com/open-meteo/open-meteo/commit/f1f0528cae60a0d72eeebdfa5195fc059e5e1a9a))
* **cmip6:** correct daily ET₀ longwave radiation and support rebuilding bias weights ([#2379](https://github.com/open-meteo/open-meteo/issues/2379)) ([df6fbd5](https://github.com/open-meteo/open-meteo/commit/df6fbd5a337e9482d9c5d3ddf099db540fb2f8d1))
* correct KNMI HARMONIE Europe wind direction ([#2362](https://github.com/open-meteo/open-meteo/issues/2362)) ([7e8b503](https://github.com/open-meteo/open-meteo/commit/7e8b503de7c68c1a3ab1573470dc5a8363d25542))
* ECMWF ECDPS downloader allow multiple short cut offs ([81125ba](https://github.com/open-meteo/open-meteo/commit/81125ba9d97c6ec5a05f4a0ecb28560530330883))
* ecmwf ecpdc downloader allow individual run download ([23e97cc](https://github.com/open-meteo/open-meteo/commit/23e97cc1fab794e29bac8c7bb0dbb49ad8ed3372))
* ecmwf ecpds download use oper always after 2026-05-12 ([66b7784](https://github.com/open-meteo/open-meteo/commit/66b7784e4ae3613a0a39db6c76b563e63e8f2c80))
* fail incomplete forecast streams on data errors ([#2359](https://github.com/open-meteo/open-meteo/issues/2359)) ([236b8fd](https://github.com/open-meteo/open-meteo/commit/236b8fd9f761eb20a0435cec677248d7726c80a0))
* force http1 for remote data requests ([#2322](https://github.com/open-meteo/open-meteo/issues/2322)) ([4110a30](https://github.com/open-meteo/open-meteo/commit/4110a301101edac1959c1f5f6cab4a5e4be3a935))
* gem_hrdps_west snowfall reads SDWE (snowpack) instead of WEASN ([#2295](https://github.com/open-meteo/open-meteo/issues/2295)) ([396cdd4](https://github.com/open-meteo/open-meteo/commit/396cdd4e60ee023a441ea30cca38a83c18da57e3))
* IFS01 downloader out of order processing ([#2352](https://github.com/open-meteo/open-meteo/issues/2352)) ([170ebbd](https://github.com/open-meteo/open-meteo/commit/170ebbd61c0fb059576d454b1373822830e1ece3))
* MeteoFrance WCS API download confused mid and high cloud cover ([#2424](https://github.com/open-meteo/open-meteo/issues/2424)) ([cbc1da7](https://github.com/open-meteo/open-meteo/commit/cbc1da784b016d1cf8ec8fd5a98bbf89c29c6091))
* Optimise S3 server performance ([#2412](https://github.com/open-meteo/open-meteo/issues/2412)) ([0e56cc8](https://github.com/open-meteo/open-meteo/commit/0e56cc80e4178e79f51265a50c9f6ac78e71be16))
* preserve fractional precipitation during interpolation ([#2361](https://github.com/open-meteo/open-meteo/issues/2361)) ([b6f42f9](https://github.com/open-meteo/open-meteo/commit/b6f42f95173e28b3ad2d153b5ccdc456d55ced3f))
* record streaming error counts by category in OmMetrics ([#2389](https://github.com/open-meteo/open-meteo/issues/2389)) ([16435b2](https://github.com/open-meteo/open-meteo/commit/16435b252235aad9241bfeed73a1646ebb1cbf21))
* Redirect ICON metadata json files ([5e2715d](https://github.com/open-meteo/open-meteo/commit/5e2715d915e5123b02a3abdff1a47b6bb43c85db))
* reject invalid prefetch ranges before scheduling downloads ([#2384](https://github.com/open-meteo/open-meteo/issues/2384)) ([8213d77](https://github.com/open-meteo/open-meteo/commit/8213d77fffc0f8b537804b76e42a17d576c47dcc))
* reject start and end dates with a day that does not exist in the month ([#2296](https://github.com/open-meteo/open-meteo/issues/2296)) ([cdbb18d](https://github.com/open-meteo/open-meteo/commit/cdbb18d054a0be0c5bf20f0e86857eec3b77a348))
* Remove GeoSphere AROME Austria from `geosphere_seamless` ([#2313](https://github.com/open-meteo/open-meteo/issues/2313)) ([e7b08a4](https://github.com/open-meteo/open-meteo/commit/e7b08a43faa1de470ffdad8577b402f6f517357d))
* remove icon visibility and prefer native dwd icon grids ([#2371](https://github.com/open-meteo/open-meteo/issues/2371)) ([fee8be5](https://github.com/open-meteo/open-meteo/commit/fee8be5a2f33334f9b41e4a7cd11b19f462578e5))
* request writeback after each superblock ([#2320](https://github.com/open-meteo/open-meteo/issues/2320)) ([c82ef3a](https://github.com/open-meteo/open-meteo/commit/c82ef3abf193a00a87164ee17fa7558b54f97519))
* retry replication ([#2341](https://github.com/open-meteo/open-meteo/issues/2341)) ([d46beaf](https://github.com/open-meteo/open-meteo/commit/d46beaf363a43b67e975ef5510f2c09388f00c4e))
* return 400 for requests without coordinates ([#2380](https://github.com/open-meteo/open-meteo/issues/2380)) ([2f6cf39](https://github.com/open-meteo/open-meteo/commit/2f6cf395ea5baf85f4640c9b366275ac301fcba3))
* return failure for CLI argument errors ([#2350](https://github.com/open-meteo/open-meteo/issues/2350)) ([345c016](https://github.com/open-meteo/open-meteo/commit/345c01630e02815b52e5672e5e725727512f634d))
* reuse current S3 readers and preserve shared cache blocks ([#2385](https://github.com/open-meteo/open-meteo/issues/2385)) ([ce30111](https://github.com/open-meteo/open-meteo/commit/ce30111954e18f7210e8979e06853e535b160350))
* s3list was not applying the deadline correctly ([5af7b1f](https://github.com/open-meteo/open-meteo/commit/5af7b1f03b896a7aafa0781c1d0b89fd84d66282))
* **sarah-3:** Use forward timestamps similar to DWD SIS ([#2301](https://github.com/open-meteo/open-meteo/issues/2301)) ([4e602cc](https://github.com/open-meteo/open-meteo/commit/4e602ccddf8e4e519855aac02ed402261800512a))
* send the correct content length for empty S3 412 responses ([#2411](https://github.com/open-meteo/open-meteo/issues/2411)) ([3f0e504](https://github.com/open-meteo/open-meteo/commit/3f0e50402da0c1af3218d40b646636d57d8cec73))
* skip HRRR 15 minutely shortwave radiation at timestep 0 ([9d467a6](https://github.com/open-meteo/open-meteo/commit/9d467a61822f07d6c2b9d211c29885c928900103))
* support aifs025 precipitation probability ([#2360](https://github.com/open-meteo/open-meteo/issues/2360)) ([c495db1](https://github.com/open-meteo/open-meteo/commit/c495db178d8999da5b70157ef5da246a413f176b))
* sync command calls handle.synchronize() after each file ([93b5e6b](https://github.com/open-meteo/open-meteo/commit/93b5e6bef0196520edcd6ffc7d902f99c4091b31))
* sync native EPS grids for deterministic ICON forecasts ([#2422](https://github.com/open-meteo/open-meteo/issues/2422)) ([bfcdcd6](https://github.com/open-meteo/open-meteo/commit/bfcdcd6c338b6ba6ef0f22fe422b5f79aa04d67e))
* Unblock background file preloads, use deadline scheduling and limit concurrency ([#2308](https://github.com/open-meteo/open-meteo/issues/2308)) ([a358d6c](https://github.com/open-meteo/open-meteo/commit/a358d6c591f21f3adbdcfa10517f761d688b527d))
* use http/1 for dwd icon downloads ([#2416](https://github.com/open-meteo/open-meteo/issues/2416)) ([8bda800](https://github.com/open-meteo/open-meteo/commit/8bda800aa15d4e6fd7f0878d5bc60b85c191d2c9))
* use madv random for atomic block cache ([#2303](https://github.com/open-meteo/open-meteo/issues/2303)) ([97132c5](https://github.com/open-meteo/open-meteo/commit/97132c51bbb138c0041ebbbe6570e4140943eb03))
* Use N+3 lookahead prefetch for multi location queries ([#2307](https://github.com/open-meteo/open-meteo/issues/2307)) ([e0e7fd5](https://github.com/open-meteo/open-meteo/commit/e0e7fd5c706e4a5d1df71b6ce15d0f60e3ddcc96))
* use separate pool for health checks again ([#2343](https://github.com/open-meteo/open-meteo/issues/2343)) ([7cc41ff](https://github.com/open-meteo/open-meteo/commit/7cc41ffa9a79c2e4c7ad4e18f13b51ab8df610aa))
* use stored timestamps and the correct row stride for run reads ([#2414](https://github.com/open-meteo/open-meteo/issues/2414)) ([1b19a38](https://github.com/open-meteo/open-meteo/commit/1b19a38b311bd67b739a69a042a7d518865d6bad))
* While preloading use new file if cached ([#2326](https://github.com/open-meteo/open-meteo/issues/2326)) ([f182671](https://github.com/open-meteo/open-meteo/commit/f1826714bb5abd4bf6d03ffb6b36bf18dea7365b))

## [1.8.0](https://github.com/open-meteo/open-meteo/compare/1.7.0...1.8.0) (2026-11-03)


### Features

* add GeoSphere Austria C-LAEF AlpeAdria 1 km model (geosphere_claef_austria) ([#2258](https://github.com/open-meteo/open-meteo/issues/2258)) ([ecd65b6](https://github.com/open-meteo/open-meteo/commit/ecd65b64d966224046aaebbcda33a216f0ebd731))
* aicon downloader ([#1769](https://github.com/open-meteo/open-meteo/issues/1769)) ([17f6624](https://github.com/open-meteo/open-meteo/commit/17f6624d97246e2c6bb6219241ee3e130c8ee3c8))
* configure S3 destinations for rolling ensemble files ([#2272](https://github.com/open-meteo/open-meteo/issues/2272)) ([d36d802](https://github.com/open-meteo/open-meteo/commit/d36d80237263a83908447730b24b1f7440a3b8a8))
* integrate ICON-D2 RUC ([#2186](https://github.com/open-meteo/open-meteo/issues/2186)) ([a48a37e](https://github.com/open-meteo/open-meteo/commit/a48a37e47d39d02215eff3541fb56d1d437ff64b))
* NOAA NCEP RRFS model integration ([#2133](https://github.com/open-meteo/open-meteo/issues/2133)) ([f3cdf74](https://github.com/open-meteo/open-meteo/commit/f3cdf746bee49044a3ec9871237057eeb282b85d))
* sync --bounding-box keeps only the chunks inside a latitude/longitude box ([#2201](https://github.com/open-meteo/open-meteo/issues/2201)) ([03d6291](https://github.com/open-meteo/open-meteo/commit/03d62919c419f1eccad8dcbbcf7f92a2dd7069b4))
* update tzdata dependency data and set env variable for override ([#2292](https://github.com/open-meteo/open-meteo/issues/2292)) ([96a72c6](https://github.com/open-meteo/open-meteo/commit/96a72c6f936de38f4f6a00baddac87c0645c4b72))
* X-RateLimit-* headers ([#2263](https://github.com/open-meteo/open-meteo/issues/2263)) ([aeab72e](https://github.com/open-meteo/open-meteo/commit/aeab72e33f6a30f1a87d1b5444fd169d536ce914))


### Bug Fixes

* architecture mismatch problems in CI due to march=native ([#2269](https://github.com/open-meteo/open-meteo/issues/2269)) ([8d1bd11](https://github.com/open-meteo/open-meteo/commit/8d1bd11b8226aabe7c091ed44b6e63ba2b5059f6))
* avoid higher priority models to override grid cells in bbox requests ([#2268](https://github.com/open-meteo/open-meteo/issues/2268)) ([cfeaa3e](https://github.com/open-meteo/open-meteo/commit/cfeaa3e81bc00fc4793ac92c71b325f3188fce16))
* best match should not depend on EPS grid artifacts ([#2238](https://github.com/open-meteo/open-meteo/issues/2238)) ([c81f031](https://github.com/open-meteo/open-meteo/commit/c81f031499821299ffaf1a570bddf9008041000a))
* bump SDK version to 1.30.0 ([2060d80](https://github.com/open-meteo/open-meteo/commit/2060d804a65d584ad546cfa246020c64f34695bd))
* **cleanup:** obsolete reader mappings ([#2244](https://github.com/open-meteo/open-meteo/issues/2244)) ([9de207f](https://github.com/open-meteo/open-meteo/commit/9de207fa9d47240915d00b6384b009accef2477e))
* **cleanup:** remove glofas reader ([#2251](https://github.com/open-meteo/open-meteo/issues/2251)) ([fc2f36e](https://github.com/open-meteo/open-meteo/commit/fc2f36e28434e53097c11530af0973752aeea0f1))
* duplicated soil temperature case in switch ([#2277](https://github.com/open-meteo/open-meteo/issues/2277)) ([3660b7d](https://github.com/open-meteo/open-meteo/commit/3660b7db86435b0d816f7b6b4f350bba03fd4e99))
* ecmwf ensemble downloader improvements ([#2210](https://github.com/open-meteo/open-meteo/issues/2210)) ([dcff54d](https://github.com/open-meteo/open-meteo/commit/dcff54d45b17649bd1485da8362667af1313cf45))
* ECMWF MARS downloads now work with the updated sync code ([#2294](https://github.com/open-meteo/open-meteo/issues/2294)) ([09019fb](https://github.com/open-meteo/open-meteo/commit/09019fba9d7731bca86c6ce4c4611481c9ae27b0))
* ERA5 last day aggregation might be missing for precipitation and solar radiation ([#2252](https://github.com/open-meteo/open-meteo/issues/2252)) ([815e0d8](https://github.com/open-meteo/open-meteo/commit/815e0d8da98fff84091df6f41c82f4cca9dc83b3))
* flaky test ([#2290](https://github.com/open-meteo/open-meteo/issues/2290)) ([be9901b](https://github.com/open-meteo/open-meteo/commit/be9901b28beeb3d440ca5fb1000a568e6dd6dd02))
* geosphere c leaf timing ([738bf3d](https://github.com/open-meteo/open-meteo/commit/738bf3d92a86d7e4cf3eeac29131ce1c244c6e86))
* Improve UKMO, NBM and HRRR solar radiation instant to backwards approximation ([#2240](https://github.com/open-meteo/open-meteo/issues/2240)) ([6922cb0](https://github.com/open-meteo/open-meteo/commit/6922cb0671bd9bf73a87d6472d8aac12be505b3e))
* Make `TimeError.reason` public so date parameter errors return their message ([#2287](https://github.com/open-meteo/open-meteo/issues/2287)) ([17140e9](https://github.com/open-meteo/open-meteo/commit/17140e9a90a860ed783a5e47dd54a16e2209521f))
* make HttpClient connections configurable ([#2259](https://github.com/open-meteo/open-meteo/issues/2259)) ([7954df6](https://github.com/open-meteo/open-meteo/commit/7954df68dfe00c5bb1637b4a99ec57cf81d7db26))
* metno use local files via curl.downloadNetCdf ([#2242](https://github.com/open-meteo/open-meteo/issues/2242)) ([8ccda52](https://github.com/open-meteo/open-meteo/commit/8ccda52e9c4e612c8ae521a749e17885aaaa0fcd))
* mfwave workaround for one of the files missing ([#2255](https://github.com/open-meteo/open-meteo/issues/2255)) ([ae5caa8](https://github.com/open-meteo/open-meteo/commit/ae5caa86c8b8b5e9c6d5f0b8b48f69dc36487bb4))
* **performance:** Use OmFileSystemManager directories to speed up chunk and yearly files discovery ([#2234](https://github.com/open-meteo/open-meteo/issues/2234)) ([7afe0fd](https://github.com/open-meteo/open-meteo/commit/7afe0fdbab87fe7948518a17346af9df907680b4))
* Prefetch can stop after the first valid prefetch ([#2232](https://github.com/open-meteo/open-meteo/issues/2232)) ([6d80d13](https://github.com/open-meteo/open-meteo/commit/6d80d13a1d4d37d0fc669701f9059812adf50509))
* Prevent NaN dewpoint at zero relative humidity ([#2289](https://github.com/open-meteo/open-meteo/issues/2289)) ([70a118d](https://github.com/open-meteo/open-meteo/commit/70a118d72264bae6c82956bb723d15c7e5368eb6))
* reject api requests if over quota ([7e6d03e](https://github.com/open-meteo/open-meteo/commit/7e6d03ef249f8eb24b5b24fa04f5ee777c9e18cb))
* remove variable filtering in static/meta.json update ([#2241](https://github.com/open-meteo/open-meteo/issues/2241)) ([7a0724b](https://github.com/open-meteo/open-meteo/commit/7a0724bead7f7dffb601d7429f4a82f65932fd4f))
* report the requested value in the forecast_days range error ([#2228](https://github.com/open-meteo/open-meteo/issues/2228)) ([c817186](https://github.com/open-meteo/open-meteo/commit/c817186004a55a77d9134235c5bf6c09ac265ef8))
* reversed NAM wind components ([#2253](https://github.com/open-meteo/open-meteo/issues/2253)) ([e10b415](https://github.com/open-meteo/open-meteo/commit/e10b415a6f4a348bda75792733f1a3ee9c7cd413))
* scale blocks to new file size during preloading ([#2276](https://github.com/open-meteo/open-meteo/issues/2276)) ([b6c8d67](https://github.com/open-meteo/open-meteo/commit/b6c8d67a21c51ec726825fb0700234fa3f15c736))
* update placeholder sdk values ([#2237](https://github.com/open-meteo/open-meteo/issues/2237)) ([5f11eaf](https://github.com/open-meteo/open-meteo/commit/5f11eafbf0e4917618870f562bd35f3a40fa240e))
* Update SDK for latest model identifier ([01ceed5](https://github.com/open-meteo/open-meteo/commit/01ceed5b028fb6ac19794c3310aed5a4f7aa6d4a))
* Use IFS saturation vapour pressure formulas ([aa2cd04](https://github.com/open-meteo/open-meteo/commit/aa2cd048e92dfdfd0eaf29bca708932aa7b27070))

## [1.7.0](https://github.com/open-meteo/open-meteo/compare/1.6.0...1.7.0) (2026-10-16)


### Features

* add environment variable to limit atomic block cache to pressure level files ([#2168](https://github.com/open-meteo/open-meteo/issues/2168)) ([f6e111e](https://github.com/open-meteo/open-meteo/commit/f6e111e5bad38910f36e86bc9abbe9f542a262a9))
* continued support for icon API domains ([#2176](https://github.com/open-meteo/open-meteo/issues/2176)) ([735f488](https://github.com/open-meteo/open-meteo/commit/735f488affdb3d8332df878ac7508d12bc51a42c))
* finish DMI migration ([#2150](https://github.com/open-meteo/open-meteo/issues/2150)) ([cc3f4e5](https://github.com/open-meteo/open-meteo/commit/cc3f4e5e956b39a56ab182faeccfd3d936ae6b4c))
* icon v1 url migration and EPS resolution switch ([#2160](https://github.com/open-meteo/open-meteo/issues/2160)) ([e758180](https://github.com/open-meteo/open-meteo/commit/e75818015239921b194b38ee147b2c1af639b15a))
* migrate cmc to generic structure ([#2147](https://github.com/open-meteo/open-meteo/issues/2147)) ([29c9a89](https://github.com/open-meteo/open-meteo/commit/29c9a892a3420e918d8cdc8975083130bb29ea4e))
* migrate ecmwf providers to generic structure ([#2149](https://github.com/open-meteo/open-meteo/issues/2149)) ([a0adc5a](https://github.com/open-meteo/open-meteo/commit/a0adc5a93aab2178aa598dc3b83f640473c862fc))
* migrate kma to generic structure ([#2146](https://github.com/open-meteo/open-meteo/issues/2146)) ([7eb1aed](https://github.com/open-meteo/open-meteo/commit/7eb1aed7429167a4533eab57ff892e74f8140cf9))
* native icon grid domains ([#1993](https://github.com/open-meteo/open-meteo/issues/1993)) ([1cd0eaa](https://github.com/open-meteo/open-meteo/commit/1cd0eaa1ed97857772a6bd968bbe373bd23636f3))


### Bug Fixes

* bounding box requests need to know about model elevation ([#2188](https://github.com/open-meteo/open-meteo/issues/2188)) ([454d6ef](https://github.com/open-meteo/open-meteo/commit/454d6ef3ef683587afac067f31627088cd111637))
* build failure in Swift 6.4 release build ([#2144](https://github.com/open-meteo/open-meteo/issues/2144)) ([fb7e804](https://github.com/open-meteo/open-meteo/commit/fb7e8046633bafe1244e16abf1c1491bae48ecca))
* bump aws-actions/configure-aws-credentials from 6.2.4 to 6.3.0 ([#2142](https://github.com/open-meteo/open-meteo/issues/2142)) ([87063f8](https://github.com/open-meteo/open-meteo/commit/87063f8bba7ed741c7e6a3288aeee67683c5f4e1))
* bump github.com/apple/swift-log from 1.15.0 to 1.15.1 in the swift-dependencies group ([#2128](https://github.com/open-meteo/open-meteo/issues/2128)) ([e669e62](https://github.com/open-meteo/open-meteo/commit/e669e6293ce2f0c70646fd61af8fe0c529fc0c53))
* bump googleapis/release-please-action from 4 to 5 ([#2127](https://github.com/open-meteo/open-meteo/issues/2127)) ([c085b34](https://github.com/open-meteo/open-meteo/commit/c085b347f599ba7d0809b321c01b8aa9fcc90eec))
* bump the swift-dependencies group across 1 directory with 10 updates ([#2158](https://github.com/open-meteo/open-meteo/issues/2158)) ([96e07bc](https://github.com/open-meteo/open-meteo/commit/96e07bc647819557b1e7bf4990d07d7d6c7bb9ec))
* correct HRRR and NAM wind direction from grid relative to true north ([#2157](https://github.com/open-meteo/open-meteo/issues/2157)) ([b06f476](https://github.com/open-meteo/open-meteo/commit/b06f4760fd1f997e5559bb380f64c5e496b4a509))
* Derive missing temperature extrema and align daily interval aggregations ([#2205](https://github.com/open-meteo/open-meteo/issues/2205)) ([4633aa1](https://github.com/open-meteo/open-meteo/commit/4633aa1250c8495539d7d988e1112281628339e5))
* DWD SIS downloader terminates too early ([001723f](https://github.com/open-meteo/open-meteo/commit/001723f21819cc51e46f94743ea355900c5705d9))
* ecmwf daily maximum/minimum temperatures ([#2202](https://github.com/open-meteo/open-meteo/issues/2202)) ([768e7a7](https://github.com/open-meteo/open-meteo/commit/768e7a74b0cd8eaa9712bcc9466d1d153c297dc8))
* ecmwf download support from azure ([#2198](https://github.com/open-meteo/open-meteo/issues/2198)) ([162976d](https://github.com/open-meteo/open-meteo/commit/162976d5ac174591d28425e417973d2308d6151b))
* icon convective snow lookups in downloader ([#2207](https://github.com/open-meteo/open-meteo/issues/2207)) ([b0ff3eb](https://github.com/open-meteo/open-meteo/commit/b0ff3ebbbafa890000ab8bc5f9598a2e4ef64dc4))
* **Meteofrance HD 15min:** 15min precipitation and snow is not available anymore ([#2120](https://github.com/open-meteo/open-meteo/issues/2120)) ([9701689](https://github.com/open-meteo/open-meteo/commit/9701689dd81ebef2d478800366c586c8a02c0c19))
* send acceptRanges in S3DataController ([#2175](https://github.com/open-meteo/open-meteo/issues/2175)) ([39a0b8c](https://github.com/open-meteo/open-meteo/commit/39a0b8c44b2ec2c86b26e89acaa2a7bb9340776f))
* separate icon model-level storage domains for native domains ([#2179](https://github.com/open-meteo/open-meteo/issues/2179)) ([082f1fb](https://github.com/open-meteo/open-meteo/commit/082f1fbcc182e2145df7e0cbd38981a146a27e64))
* static file uploading ([#2145](https://github.com/open-meteo/open-meteo/issues/2145)) ([690aa0b](https://github.com/open-meteo/open-meteo/commit/690aa0b321e4950a0dbf70a8cdf93ecd64044e47))
* static resource path for ensemble mean domains where missing ([#2212](https://github.com/open-meteo/open-meteo/issues/2212)) ([78f2209](https://github.com/open-meteo/open-meteo/commit/78f2209665998613bca32ae2709e1559bbd618eb))
* support bounding box requests for native grids ([#2169](https://github.com/open-meteo/open-meteo/issues/2169)) ([ad179c7](https://github.com/open-meteo/open-meteo/commit/ad179c7b39e443b579f391482c1aa41799aa9af0))
* sync exits non-zero when a model failed ([#2171](https://github.com/open-meteo/open-meteo/issues/2171)) ([f625df2](https://github.com/open-meteo/open-meteo/commit/f625df2c2b2d29d7837b1c71660fb226b1864f9b))
* syncing icon models synchronizes native icon models as well ([#2203](https://github.com/open-meteo/open-meteo/issues/2203)) ([b8793ea](https://github.com/open-meteo/open-meteo/commit/b8793ead9d38a7ddc3f5ff6a01440fde4c3b7b29))
* throw 404 on fileNotFound in S3DataController ([#2181](https://github.com/open-meteo/open-meteo/issues/2181)) ([290493f](https://github.com/open-meteo/open-meteo/commit/290493ffb9b5ee66fb1336219487a346eb27d191))
* Use actual step length to scale GEM accumulated variables ([#2180](https://github.com/open-meteo/open-meteo/issues/2180)) ([a5aac75](https://github.com/open-meteo/open-meteo/commit/a5aac75ca4aed1e1a97dd7e09564f0e06a8359f0))
* Use backwards averages for minTwo, maxTwo and sum cases ([#2204](https://github.com/open-meteo/open-meteo/issues/2204)) ([713bed5](https://github.com/open-meteo/open-meteo/commit/713bed562292d72d92bac6b0f6349359d286bcb5))

## [1.6.0](https://github.com/open-meteo/open-meteo/compare/1.5.7...1.6.0) (2026-09-10)


### Features

* migrate marine API to generic readers ([#2080](https://github.com/open-meteo/open-meteo/issues/2080)) ([5242c2b](https://github.com/open-meteo/open-meteo/commit/5242c2ba02dd7d7aba715ee059049ddd98133a63))


### Bug Fixes

* accept Unix timestamps in OpenAPI response schemas ([#2107](https://github.com/open-meteo/open-meteo/issues/2107)) ([930063f](https://github.com/open-meteo/open-meteo/commit/930063f12047363861f775c685c16a98b52dbfe4))
* avoid nan encoding in json output writer ([#2115](https://github.com/open-meteo/open-meteo/issues/2115)) ([8730249](https://github.com/open-meteo/open-meteo/commit/8730249ffbb41af4ec11b9ac6f7ba66393aae6b7))
* avoid nonfinite values in ProjectionGrid before integer conversion ([#2118](https://github.com/open-meteo/open-meteo/issues/2118)) ([0b462a4](https://github.com/open-meteo/open-meteo/commit/0b462a4e1a2005d6cb6b767c049fdee5400dbc6f))
* bump aws-actions/configure-aws-credentials from 6.2.3 to 6.2.4 ([#2105](https://github.com/open-meteo/open-meteo/issues/2105)) ([175a30a](https://github.com/open-meteo/open-meteo/commit/175a30a1825ac1747e47b637a9d212f76ffb2e07))
* bump the swift-dependencies group with 9 updates ([#2106](https://github.com/open-meteo/open-meteo/issues/2106)) ([fb4b569](https://github.com/open-meteo/open-meteo/commit/fb4b569ebf6d20db8eb1097587d187317546cfbf))
* check whether OmFileSystemManager is initialized before spawning background tasks ([#2103](https://github.com/open-meteo/open-meteo/issues/2103)) ([a787d56](https://github.com/open-meteo/open-meteo/commit/a787d567e7e08852f4e0b05ac64731e926938040))
* DWD SIS downloader allow gap filling if single timesteps are missing ([#2111](https://github.com/open-meteo/open-meteo/issues/2111)) ([8e46661](https://github.com/open-meteo/open-meteo/commit/8e4666118978ad9e7219d98c3ab17de873a547ab))
* Large numbers could fail in the number to string formatter ([#2109](https://github.com/open-meteo/open-meteo/issues/2109)) ([56781e9](https://github.com/open-meteo/open-meteo/commit/56781e9cd9a4e8e9a9a7bb995ece9d40f94abc31))
* nan coordinates resulting from inverse projection at origin in laea ([#2114](https://github.com/open-meteo/open-meteo/issues/2114)) ([2f58838](https://github.com/open-meteo/open-meteo/commit/2f588383295fa2b8b80dbd9a886c7f2bd78b2585))
* print api key usage before upload ([4455deb](https://github.com/open-meteo/open-meteo/commit/4455debbb5244c469a39ddf612aa16393b624a42))
* reuse cache keys across 8MB boundary in OmReaderBlockCache ([#2117](https://github.com/open-meteo/open-meteo/issues/2117)) ([d957fcd](https://github.com/open-meteo/open-meteo/commit/d957fcd50782eb98d45c86e39a3bbecc678afb83))
* throw noDataAvailableForThisLocation error for single locations ([#2101](https://github.com/open-meteo/open-meteo/issues/2101)) ([aab9843](https://github.com/open-meteo/open-meteo/commit/aab9843bd50d58e5edff749334c63a3395b94ea8))
* track number of calls for each model ([2286452](https://github.com/open-meteo/open-meteo/commit/2286452907fca985d76b99fb69fd606ae3644eff))
* US AQI thresholds ([#2100](https://github.com/open-meteo/open-meteo/issues/2100)) ([4958504](https://github.com/open-meteo/open-meteo/commit/495850487c4411f0f3c4ac66202a3c854ad0dd87))
