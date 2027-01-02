# 🌤 Open-Meteo Weather API

[![Test](https://github.com/open-meteo/open-meteo/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/open-meteo/open-meteo/actions/workflows/test.yml) [![GitHub license](https://img.shields.io/github/license/open-meteo/open-meteo)](https://github.com/open-meteo/open-meteo/blob/main/LICENSE) [![license: CC BY 4.0](https://img.shields.io/badge/license-CC%20BY%204.0-lightgrey.svg)](https://creativecommons.org/licenses/by/4.0/) [![Twitter](https://img.shields.io/badge/follow-%40open__meteo-1DA1F2?logo=x&style=flat)](https://twitter.com/open_meteo) [![Mastodon](https://img.shields.io/badge/Mastodon-%40openmeteo-6364FF?logo=mastodon&style=flat)](https://fosstodon.org/@openmeteo) [![DOI](https://img.shields.io/badge/DOI-10.5281%2Fzenodo.7970649-blue)](https://doi.org/10.5281/zenodo.7970649)

Open-Meteo is an open-source weather API that offers free access for non-commercial use. No API key is required, so you can start using it immediately.

Explore the [API documentation](https://open-meteo.com/en/docs) or follow the [Open-Meteo blog](https://openmeteo.substack.com) for project updates.

```bash
curl "https://api.open-meteo.com/v1/forecast?latitude=52.52&longitude=13.41&hourly=temperature_2m"
```

## Features

- [Hourly weather forecast](https://open-meteo.com/en/docs) for up to 16 days
- Global weather models with 11 km resolution and regional models with resolutions as fine as 1.5 km
- Weather model updates every hour for Europe and North America
- 80 years [Historical Weather API](https://open-meteo.com/en/docs/historical-weather-api)
- Based on the best weather models: [NOAA GFS with HRRR](https://open-meteo.com/en/docs/gfs-api), [DWD ICON](https://open-meteo.com/en/docs/dwd-api), [MeteoFrance Arome&Arpege](https://open-meteo.com/en/docs/meteofrance-api), [ECMWF IFS](https://open-meteo.com/en/docs/ecmwf-api), [JMA](https://open-meteo.com/en/docs/jma-api), [GEM HRDPS](https://open-meteo.com/en/docs/gem-api), [MET Norway](https://open-meteo.com/en/docs/metno-api)
- [Marine Forecast API](https://open-meteo.com/en/docs/marine-weather-api), [Air Quality API](https://open-meteo.com/en/docs/air-quality-api), [Geocoding API](https://open-meteo.com/en/docs/geocoding-api), [Elevation API](https://open-meteo.com/en/docs/elevation-api), [Flood API](https://open-meteo.com/en/docs/flood-api)
- Lightning fast APIs with response times below 10 ms
- Servers located in Europe and North America, with GeoDNS for low latency and high availability
- No API key required, CORS supported, no ads, no tracking, not even cookies
- Free for non-commercial use with data under Attribution 4.0 International (CC BY 4.0)
- Source code available under AGPLv3

## How does Open-Meteo work?

Open-Meteo uses open weather forecasts published by national weather services. These numerical weather predictions are free to download, but working with them requires expertise in binary file formats, grid systems, map projections, and weather forecasting.

Open-Meteo combines high-resolution regional and global weather models. More than 5 TB of data is downloaded and processed daily from multiple national weather services. The processed data is stored in a custom file format optimized for compressed time-series access, such as retrieving a multi-day temperature forecast for one location.

Open-Meteo provides complete access to its source code and openly lists its data sources, with credit to the national weather services that produce them. You can launch your own weather API with Docker or the prebuilt Ubuntu package, inspect every stage of data processing, and adapt the service to your needs. Contributions are welcome.

The API is available for non-commercial use at no cost. It combines frequently updated regional and global models to select suitable forecast data for locations worldwide.

## Resources

- The [API documentation](https://open-meteo.com/en/docs) covers all public endpoints. Its source code and the API generator are maintained in the [Open-Meteo website repository](https://github.com/open-meteo/open-meteo-website).
- The free non-commercial API is hosted at [api.open-meteo.com](https://api.open-meteo.com/v1/forecast?latitude=52.52&longitude=13.41&hourly=temperature_2m), with GeoDNS routing requests to servers in Europe and North America. The API server source code is in this repository.
- The geocoding API source code is maintained in the [geocoding-api repository](https://github.com/open-meteo/geocoding-api).
- Larger changes are announced in the [Open-Meteo Blog](https://openmeteo.substack.com)
- The [Open-Meteo weather database](https://github.com/open-meteo/open-data) is redistributed through the AWS Open Data Sponsorship Program.

## Who is using Open-Meteo?

Apps:

- [AirIndex Today](https://airindex.today/) Air quality forecasts across the globe.
- [AllergyTJ](https://allergy.tj) Pollen risk and air quality tracker for Tajikistan, combining seasonal pollen calendars with live weather and AQI data.
- [Alpine Conditions](https://www.alpineconditions.com) Allows a user to compare multiple models at once & create ensemble forecasts for any location
- [BusyRunner](https://busyrunner.com/) Allows users to plan their weekly runs based on the weather.
- [Breezy Weather](https://github.com/breezy-weather/breezy-weather) A feature-rich, free and open source Material 3 Expressive Android weather app.
- [Breether](https://mountain-cairn.github.io/breether.github.io) A fork of Breezy Weather for the web with multiple features added.
- [Calendrier Tempo](https://www.calendrier-tempo.fr/) Forecasts the EDF Tempo day colour (blue, white or red), which sets the electricity price for Tempo customers in France, up to 15 days ahead, using Open-Meteo forecasts for 9 French cities. Free, French-language site.
- [Calima Canarias](https://calimacanarias.com) Real-time Saharan dust (calima) forecast and air quality monitoring for the Canary Islands and the rest of Spain.
- [Cirrus](https://github.com/woheller69/omweather) Android Weather App
- [ClearSkys](https://clearskys.app) Free stargazing forecast and astronomy planning tool that combines Open-Meteo weather data with cloud cover, visibility, darkness, astronomical events and celestial object tracking to help users find the best nights for observing the night sky. Features location-specific forecasts, satellite and planetary visibility, and a simple rating to show whether conditions are worth heading outside for.
- [Cli Mate](https://climatemate.app) Free, ad-free weather and climate app for young people, with a globe you can look through to see today's weather and how your town's climate has changed since 1950, plus free climate change lessons for schools. No account needed.
- [Clima](https://f-droid.org/packages/co.prestosole.clima/) Beautiful, minimal, and fast weather app
- [Cloudbase Predictor](https://cloudbasepredictor.github.io/landing/) Free and open-source soaring forecast for paraglider, hang-glider and sailplane pilots: thermals, cloudbase, wind by altitude and Stüve diagrams. Android and web.
- [Costaviva](https://costaviva.org) Fishing conditions hour by hour for anglers in Spain, Portugal and New Zealand: tides, waves, swell, wind and a fishing index for each spot, from Open-Meteo weather and marine forecasts.
- [CycleWeather](https://cycleweather.app) CycleWeather is a free iOS weather app for cyclists, showing a color-coded 7-day hourly forecast — temperature (feels-like), precipitation, wind, air quality, and UV — with rain alerts and radar, all in one glanceable view.
- [Drizz.li](https://drizz.li) Open-source and statically-hosted weather site that turns Open-Meteo API data into detailed, localized forecasts with custom charts and an embedded weather map.
- [DroneWeather](https://play.google.com/store/apps/details?id=xyz.droneweather.app) Weather forecasts, satellite count, and KP index for drone pilots.
- [duskline](https://dusklineweather.pages.dev/) Installable PWA with worldwide search, 10-day forecasts, air quality, NWS alerts for the U.S., and 30 interface languages — no account, no backend, no tracking.
- [Emergency Monitor](https://emergencymonitor.app/en/) Free live map of emergency calls and official warnings per country, with Open-Meteo forecasts for the local weather.
- [Emojiton Weather](https://emojiton.com/weather) Get the local weather forecast for your location with fun emoji representations
- [Enfilade](https://enfilade.guide/en) Hand-edited museum guide that uses the hourly forecast to say whether today or tomorrow is a day for the open-air museums of a city: parks, gardens, cemeteries.
- [Evaporative Cooler Forecaster](https://SwampCooler.app) Swamp cooler effectiveness forecast with cost & energy savings, Android/iOS app
- [FlyDecision](https://flydecision.com/) Automated weather forecast analysis and flight condition scoring for paragliding pilots, with interactive takeoff mapping.
- [Frontside](https://frontside.live) Ranks every surf break near you on one map from Open-Meteo marine and wind forecasts, scored per break, so you know which one is worth the drive today. Free web app, no login.
- [Going Blue](https://going.blue/) Expedition weather forecasts via satellite, with a custom codec that packs hundreds of forecast data points into each message.
- [Heat Rules](https://heatrules.com/) A free browser-based calculator for occupational heat exposure limits. Inputs: location, work intensity, acclimatization status. Outputs: work/rest schedule, water intake, and the standard each number comes from.
- [Heliora](https://heliora.app/) Free browser planner for the Sun, Moon and Milky Way against the real terrain horizon. Shows forecast cloud cover for the next 16 days and 20-year ERA5 clear-sky odds for any pin and date.
- [Home Assistant](https://www.home-assistant.io/integrations/open_meteo/) A popular open source smart home platform.
- [huckepack](https://huckepack.me) Compare official long-distance hiking trails worldwide: each trail page shows the climate at the route's high and low points by month (day highs, night lows, wet, snow and frost days, wind), averaged over 30 years of Open-Meteo's ERA5 open data.
- [Horizonte Aparente](https://horizonteaparente.com/) A Spanish-language astronomy website offering interactive astronomical resources for the Dominican Republic, using Open-Meteo for current weather conditions and nighttime astronomical observing forecasts.
- [Lively Weather](https://www.rocksdanister.com/weather) Windows native weather app powered by DirectX12 animations.
- [LSPC Weather](https://amelia-m.github.io/lspc-weather/) Skydiving weather dashboard for one drop zone (Lincoln Sport Parachute Club, Nebraska): winds aloft by altitude for freefall drift, cloud cover and a 10-day outlook from Open-Meteo beside the NWS forecast and the nearest METAR. Free, open source, no account. ([source](https://github.com/amelia-m/lspc-weather)).
- [LunaLink](https://www.lunalink.de/) Sun and moon calendar for hunters, anglers and nature observers: hour-by-hour moon brightness, twilight and solunar times next to a 10-day hourly weather forecast for any location in Europe, from the Mediterranean to the North Pole. Free, no account, available in 24 languages.
- [Meteo-Fly](https://meteo-fly.com) Free flight-weather charts for paraglider & hang-glider pilots.
- [Meteogram](https://meteogram.dev) Free iPhone and iPad weather app that shows the forecast as a classic meteogram: temperature, rain, clouds, wind with gusts and pressure on one time axis. Shows which weather model each hour comes from and lets you pick the model. Widgets, 16 languages, no ads, no account, no tracking.
- [Meteograph](https://github.com/timbortnik/widget) Open-source Android home-screen weather widget showing a meteogram with 48-hour and 7-day forecasts; no ads, no tracking, no account. ([Google Play](https://play.google.com/store/apps/details?id=org.bortnik.meteogram))
- [MeteoHist](https://yotka.org/meteo-hist) A web app to create interactive temperature and precipitation graphs for places around the world
- [monkeysnow](https://github.com/kcluit/monkeysnow) The most customizable resort/snow forecast website for ski and board!
- [Mousam](https://amit9838.github.io/mousam/) A weather app for GNU/Linux that displays the weather at a glance
- [Munetios Weather](https://weather.munetios.com) A privacy-first, non-commercial weather web app using Open-Meteo data with no tracking.
- [NIGHT](https://getnight.app/) Android app that scores each night for astrophotography against your own telescope, camera and filters, and shows when the clear window opens and ends.
- [OnSun](https://onsun.app/) Solar forecast app for iOS and Android that shows how much power a home's solar panels will make and when, through each day of the week ahead, and suggests when to run the dishwasher, washing machine or EV charger on your own solar. No hardware or account needed.
- [OSS Weather](https://github.com/Akylas/oss-weather) - Multi-model/multi-provider Open Source Android/iOS Weather app
- [Overmorrow](https://github.com/bmaroti9/Overmorrow) A modern material design Android weather app.
- [PointWx](https://hh.guidocioni.it/pointwx/) Dash application with interactive plots (from beginner-friendly to weather-enthusiast level) easily deployable
- [Pollen Today](https://pollen.today) Real-time pollen and allergen forecasts across Europe.
- [Precip](https://precip.ai) Hyperlocal weather history and forecast app for Android, iOS, and Web.
- [QuickWeather](https://github.com/TylerWilliamson/QuickWeather) Fast, free, and open source Android app
- [Rain](https://github.com/DarkMooNight/Rain) Free, open source, beautiful, minimal and fast weather app
- [Raindrop](https://github.com/metalfoxdev/Raindrop) Simple and intuitive weather app for the linux terminal.
- [Rapid Update Wind Map](https://wind.zink.tv) Hourly updated short term wind forecasts. Based on rapid update models. Also for wind sports.
- [Road Vagabond](https://roadvagabond.com) A camping destination discovery app showing zones within your drive time with weather-based filtering.
- [Seantral](https://seantral.com) Sea conditions hour by hour along the Italian coast, with a 0-10 score per activity (swimming, snorkelling, diving, SUP, kayak, boat, sailing, fishing) from Open-Meteo wind and wave data and measured coast shelter. Free web app.
- [ShackScreen](https://github.com/maxhayim/ShackScreen) Free, open-source launcher dashboard for the TV in a ham radio shack (Android TV, Google TV, Fire TV and tablets). Its Weather widget shows current conditions, the next hours, sunrise or sunset and UV from Open-Meteo.
- [SkyMuse](https://github.com/cakephone/skymuse) Minimal, privacy-respecting weather app. Built with web technologies.
- [Slideshow](https://slideshow.digital/) Digital Signage app for Android
- [Slopie](https://slopie.app) 3D ski map of more than 4,000 ski resorts on iPhone, Android and the web, with each resort's forecast of new snow, wind and the freezing level at its summit, middle and base.
- [Snow Forecast](https://snowforecast.me/) Snow forecasts for US cities and more than 300 ski resorts from Open-Meteo, with a public page comparing saved forecasts with station reports. Web, iPhone and Android.
- [Snowlist](https://snowlist.org) Ski resort ratings from open data, with snow forecasts and ERA5 snowfall history for 150+ resorts.
- [Snow Now](https://snow-now.com/) Free snow and mountain forecasts for ski resorts and 10,800 mountains, in 14 languages.
- [Snowvy](https://snowvy.com/) A 3D snow map for ski resorts and ski touring. Compare snow depth and conditions on individual slopes using weather data from Open-Meteo.
- [solXpect](https://github.com/woheller69/solxpect) Android app which forecasts the output of your solar power plant
- [ThaiFloodRisk](https://thaifloodrisk.com/en) Flood risk scores and daily flood odds for Bangkok and Thailand, built on Open-Meteo forecast, historical weather, river discharge (Flood API) and marine data.
- [The Weather](https://weather.jamesdinovo.com) A detailed, installable, progressive web application
- [truthclimate](https://www.truthclimate.com) Discover how weather and climate changed all around the world.
- [Typhoon](https://archisman-panigrahi.github.io/typhoon) A stylish weather app for GNU/Linux that acts as a desktop widget
- [Ullr Says](https://ullrsays.com/) Free "ski today, call in sick, or stay home?" verdicts for 90 ski areas in the western US and Canada, from Open-Meteo summit and base forecasts.
- [UVI Today](https://uvi.today) UV index forecasts with WHO sun protection guidelines, using CAMS air quality data via Open-Meteo.
- [Vodostaj](https://vodostaj.urosk.net/en) Free Slovenian river levels, flow and water temperature from 193 gauging stations, combined with multi-model weather forecasts.
- [Weather Please](https://github.com/ggaidelevicius/weather-please/) Clean and minimal new tab replacement for browsers
- - [Deniz Hava Pro](https://havadeniz.com) Free marine weather and workability planning for ports, breakwaters and offshore operations (TR/EN/AR)
- [Weather](https://github.com/GustavLindberg99/AndroidWeather) Free, open source, simple and complete weather app for Android
- [Weather Pulse](https://weatherpulse.eu/) Weather forecasts in Bulgarian and six other languages: the median of ECMWF, ICON and GFS with a forecast-confidence indicator, mountain passes, ski resorts, sea temperature and air quality for Bulgaria and Europe.
- [Weather.io](https://weather.roessner.tech) A simple Progressive Web App (PWA) for checking the weather.
- [WeatherAI](https://play.google.com/store/apps/details?id=com.kingfu.weatherai) WeatherAI offers an intuitive user experience that makes checking the weather a breeze.
- [WeatherGraph](https://weathergraph.app) Apple Watch App
- [WeatherMaster](https://github.com/PranshulGG/WeatherMaster) A Weather app for android inspired by the Google Pixel weather app.
- [Weatherian](https://weatherian.com/) Multi-model meteogram (multi-platform)
- [Weather Journey](https://weatherjourney.com/) Historical weather records, temperature trends & climate anomalies for 6,000+ cities since 1940.
- [WeatherVS](https://weathervs.com/) Compare weather conditions between any two cities to evaluate travel comfort and suitability.
- [weewx-DWD](https://github.com/roe-dl/weewx-DWD) Weather forecasts etc. for WeeWX
- [WetBulb](https://github.com/Isma1306/wetbulb-forecast) A simple app that shows you the wetbulb temp 24h forecast and tells you if it is dangerous.
- [WetBulbTracker](https://wetbulbtracker.com) Heat stress (WBGT) forecasts, map and calculator for outdoor work and sports, on the web, iOS and Android.
- [Where Boats Anchor](https://whereboatsanchor.com) Where boats stayed the night, and in what wind, worldwide from AIS. Open-Meteo gives each bay tonight's forecast and the 7-day wind. Free web app, no login.
- [WorldWeatherMonitor](https://world-weather-monitor.vercel.app/) An interactive world weather map that displays real-time weather conditions for cities around the globe.

Repositories:

- [biome](https://github.com/SqrtMinusOne/biome) Bountiful Interface to Open Meteo for Emacs
- [Captain Cold](https://github.com/cburton-godaddy/captain-cold) Simple Open-Meteo -> Discord integration
- [DIY Arduino esp8266 weather station](https://github.com/AlexeyMal/esp8266-weather-station) esp8266 weather station using Open-Meteo API, an embedded C++ implementation example
- [Homepage](https://github.com/benphelps/homepage/) A highly customizable homepage (or startpage / application dashboard) with Docker and service API integrations.
- [outdoor-embeds](https://github.com/Great-Outdoor-Hubs/outdoor-embeds) Dependency-free embeddable surf and marine forecast widget, no build step and no API key
- [skycast](https://github.com/mylcin/skycast) Terminal weather CLI (npm): forecasts, air quality and pollen, status-bar lines and an MCP server; no API key, and it answers from its cache when offline
- [Spots Guru](https://www.spots.guru) Weather forecast for lazy, the best wind & wave spots around you.
- [Weather-Cli](https://github.com/Rayrsn/Weather-Cli) A CLI program written in golang that allows you to get weather information from the terminal
- [WeatherReport.jl](https://github.com/vnegi10/WeatherReport.jl) A simple weather app for the Julia REPL
- [wthrr-the-weathercrab](https://github.com/tobealive/wthrr-the-weathercrab) Weather companion for the terminal
- [weather-cli-dualprovider](https://github.com/jimishol/weather-cli-dualprovider) Minimal Bash CLI (single-file core; requires weather.en) fetching Open-Meteo forecasts with a fallback provider; localized WMO descriptions. License: GPL-3.0.

Other:

- [Menubar Weather](https://www.raycast.com/koinzhang/menubar-weather) A Raycast extension that displays live weather information in your menu bar
- [MiniPavi](https://www.minipavi.fr/emulminitel/) Vintage French Minitel (a kind of BBS) weather forecast service (type "METEO" keyword on welcome Minitel screen)
- [OFM-InternetWeatherModule](https://github.com/OpenKNX/OFM-InternetWeatherModule) An OpenKNX module to provide data of weather services on KNX-bus (configurable via ETS)
- Contributions welcome!

Do you use Open-Meteo? Please open a pull request and add your repository or app to the list!

## Client SDKs

- .Net 8 / C#: https://github.com/colinnuk/open-meteo-dotnet-client-sdk
- Android library for Geocoding API: https://github.com/woheller69/OmGeoDialog
- Dart / Flutter: https://github.com/neursh/open-meteo-dart
- Dart / Flutter (all APIs, typed): https://github.com/petyaas/weather_open_meteo_client
- Go: https://github.com/HectorMalot/omgo
- Kotlin: https://github.com/open-meteo/open-meteo-api-kotlin
- PHP for Geocoding API: https://gitlab.com/flibidi67/open-meteo-geocoding
- PHP Laravel: https://github.com/michaelnabil230/laravel-weather
- PHP Symfony 6.2: https://gitlab.com/flibidi67/open-meteo
- Python: https://github.com/open-meteo/python-requests
- R: https://github.com/tpisel/openmeteo
- Rust: https://github.com/angelodlfrtr/open-meteo-rs
- TypeScript: https://github.com/open-meteo/typescript

Contributions welcome! Writing a SDK for Open-Meteo is more than welcome and a great way to help users.

## Support

If you encounter a bug, please [open an issue](https://github.com/open-meteo/open-meteo/issues). For general ideas, questions, and community support, use [GitHub Discussions](https://github.com/open-meteo/open-meteo/discussions).

For other enquiries, contact info@open-meteo.com.

## Run your own API

You can self-host Open-Meteo with Docker or prebuilt packages for Ubuntu 22.04 and 24.04 LTS (amd64). The API can access the public Open-Meteo database remotely and cache requested data locally, so you do not need to download complete weather models to get started.

- Follow the [Getting Started guide](docs/getting-started.md) to launch an API instance.
- See [Downloading Weather Models](docs/downloading-datasets.md) to maintain a local weather database.
- See [Running Open-Meteo on Multiple Nodes](docs/sync-command.md) for distributed deployments.

## Terms & Privacy

Open-Meteo APIs are free for open-source developers and non-commercial use. We do not restrict access, but ask for fair use.

If your application exceeds 10'000 requests per day, please contact us. We reserve the right to block applications and IP addresses that misuse our service.

For commercial use of Open-Meteo APIs, please contact us.

All data is provided as-is without any warranty.

We do not collect any personal data. We do not share any personal information. We do not integrate any third party analytics, ads, beacons or plugins.

## Data License

API data is offered under the Attribution 4.0 International license (CC BY 4.0).

You are free to share: copy and redistribute the material in any medium or format and adapt: remix, transform, and build upon the material.

Attribution: You must give appropriate credit, provide a link to the license, and indicate whether changes were made. You may do so in any reasonable manner, but not in any way that suggests the licensor endorses you or your use.

Include an attribution link next to any location where Open-Meteo data is displayed, for example:

<a href="https://open-meteo.com/">Weather data by Open-Meteo.com</a>

## Source Code License

Open-Meteo is open-source under the GNU Affero General Public License Version 3 (AGPLv3) or any later version. You can [find the license here](LICENSE). Exceptions are third party source-code with individual licensing in each file.
