# ================================
# Build image contains swift compiler and libraries like netcdf or eccodes
# ================================
FROM ghcr.io/open-meteo/docker-container-build:0.0.13@sha256:84debebe72af4e0ff7595bc8565be5df538e66d0035d95c60b5b40e18d37667d AS build
WORKDIR /build

# First just resolve dependencies.
# This creates a cached layer that can be reused
# as long as your Package.swift/Package.resolved
# files do not change.
COPY ./Package.* ./
RUN ENABLE_PARQUET=TRUE swift package resolve

# Copy entire repo into container
COPY . .

# Compile with optimizations
RUN ENABLE_PARQUET=TRUE MARCH_SKYLAKE=TRUE swift build -c release


# ================================
# Run image contains swift runtime libraries, netcdf, eccodes, cdo and cds utilities
# ================================
FROM ghcr.io/open-meteo/docker-container-run:0.1.1@sha256:82d0e69bcbcb7a340f138c01738d4ff36de19aea1b3bc78c332f992bb6438dde

ENV ICU_TIMEZONE_FILES_DIR=/usr/share/zoneinfo-icu/44/le

# Create a openmeteo user and group with /app as its home directory
RUN useradd --user-group --create-home --system --skel /dev/null --home-dir /app openmeteo

# Switch to the new home directory
WORKDIR /app

# Copy build artifacts
COPY --from=build --chown=openmeteo:openmeteo /build/.build/release/openmeteo-api /app
RUN mkdir -p /app/Resources
# COPY --from=build --chown=openmeteo:openmeteo /build/Resources /app/Resources
COPY --from=build --chown=openmeteo:openmeteo /build/.build/release/SwiftTimeZoneLookup_SwiftTimeZoneLookup.resources /app/Resources/SwiftTimeZoneLookup_SwiftTimeZoneLookup.resources
COPY --from=build --chown=openmeteo:openmeteo /build/Public /app/Public

# Attach a volumne
RUN mkdir /app/data && chown openmeteo:openmeteo /app/data
VOLUME /app/data

# Ensure all further commands run as the openmeteo user
USER openmeteo:openmeteo

# Start the service when the image is run, default to listening on 8080 in production environment 
ENTRYPOINT ["./openmeteo-api"]
CMD ["serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
