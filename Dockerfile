# ================================
# Build image contains swift compiler and libraries like netcdf or eccodes
# ================================
FROM ghcr.io/open-meteo/docker-container-build-noble:0.1.0@sha256:cf767f50d6034eccfcc499b06e46bc296d60560e36cc2cb0b86e7259bbf6ed30 AS build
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
# Noble runtime with Swift, NetCDF, ecCodes and Parquet libraries
# ================================
FROM ghcr.io/open-meteo/docker-container-run-noble:1.0.0@sha256:9eb8a3390b0a8aa7b589ef9e29e0cb6627233e2436bc651183e90d8202e7de80

ENV ICU_TIMEZONE_FILES_DIR=/usr/share/zoneinfo-icu/44/le

# Create an openmeteo user and group with /app as its home directory
RUN useradd --user-group --create-home --system --skel /dev/null --home-dir /app openmeteo

# Switch to the new home directory
WORKDIR /app

# Copy build artifacts
COPY --from=build --chown=openmeteo:openmeteo /build/.build/release/openmeteo-api /app
# SwiftPM's generated bundle layout varies by toolchain. Use the pinned package's
# databases at the path expected by TimezoneWithOffset.
COPY --from=build --chown=openmeteo:openmeteo /build/.build/checkouts/SwiftTimeZoneLookup/Sources/SwiftTimeZoneLookup/Resources/timezone*.bin /app/Resources/SwiftTimeZoneLookup_SwiftTimeZoneLookup.resources/
COPY --from=build --chown=openmeteo:openmeteo /build/Public /app/Public

# Attach a volume
RUN mkdir /app/data && chown openmeteo:openmeteo /app/data
VOLUME /app/data

# Ensure all further commands run as the openmeteo user
USER openmeteo:openmeteo

# Start the service when the image is run, default to listening on 8080 in production environment
ENTRYPOINT ["./openmeteo-api"]
CMD ["serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
