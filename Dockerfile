FROM docker.io/library/dart:3.11 AS builder

WORKDIR /app
COPY pubspec.yaml pubspec.lock ./
RUN dart pub get

COPY bin/ bin/
COPY lib/ lib/
RUN dart compile exe bin/gpth.dart -o /app/gpth

FROM docker.io/library/debian:bookworm-slim

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      libimage-exiftool-perl \
      7zip \
      ca-certificates && \
    rm -rf /var/lib/apt/lists/*

COPY --from=builder /app/gpth /usr/local/bin/gpth

WORKDIR /data
ENTRYPOINT ["gpth"]
CMD ["--input", "/data/Google Photos", "--output", "/data/Organized Photos", "--keep-input"]
