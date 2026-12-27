FROM ghcr.io/open-meteo/docker-container-build-noble:0.1.0@sha256:cf767f50d6034eccfcc499b06e46bc296d60560e36cc2cb0b86e7259bbf6ed30 AS build
WORKDIR /build
ENV ENABLE_PARQUET=TRUE MARCH_SKYLAKE=TRUE

# Keep dependency resolution cached across source changes.
COPY Package.swift Package.resolved ./
RUN --mount=type=cache,target=/root/.cache/org.swift.swiftpm,sharing=locked \
    swift package resolve

COPY Plugins/ Plugins/
COPY Tools/GitVersionGenerator/ Tools/GitVersionGenerator/
COPY Sources/ Sources/
COPY Tests/ Tests/
RUN swift build -c release --product openmeteo-api

FROM ghcr.io/open-meteo/docker-container-run-noble:1.0.0@sha256:9eb8a3390b0a8aa7b589ef9e29e0cb6627233e2436bc651183e90d8202e7de80 AS runtime
ENV ICU_TIMEZONE_FILES_DIR=/usr/share/zoneinfo-icu/44/le

RUN useradd --system --user-group --create-home --home-dir /app --skel /dev/null openmeteo \
    && install -d -o openmeteo -g openmeteo /app/data
WORKDIR /app

COPY --from=build /build/.build/release/openmeteo-api ./
# Use the package databases directly because SwiftPM's bundle layout varies by toolchain.
COPY --from=build /build/.build/checkouts/SwiftTimeZoneLookup/Sources/SwiftTimeZoneLookup/Resources/timezone*.bin ./Resources/SwiftTimeZoneLookup_SwiftTimeZoneLookup.resources/
COPY Public/ Public/

USER openmeteo:openmeteo
VOLUME ["/app/data"]
EXPOSE 8080
ENTRYPOINT ["./openmeteo-api"]
CMD ["serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
