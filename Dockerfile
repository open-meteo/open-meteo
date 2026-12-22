# ================================
# Build image contains swift compiler and libraries like netcdf or eccodes
# ================================
FROM ghcr.io/open-meteo/docker-container-build:0.0.10@sha256:7455e7fcf7013373bce410b3683112977cd1be5260c9927ef5278a5337c05598 AS build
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
FROM ghcr.io/open-meteo/docker-container-run:0.0.17@sha256:1836507a267231677fa1b229205ee53a41d79af226a623b0f4935f196900d516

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
