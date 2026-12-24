# syntax=docker/dockerfile:1
# ldez/traefik-certs-dumper, rebuilt every week: the Go binary with the newest Go and current versions of the
# modules with security fixes, on a current Alpine. Upstream releases rarely, so its image carries months-old
# Go stdlib / x/net / Alpine fixes. Renovate bumps the upstream tag and both base images.

# renovate: datasource=github-tags depName=ldez/traefik-certs-dumper
ARG UPSTREAM_VERSION=v2.11.4

FROM golang:1.27.5-alpine3.25@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS build
ARG UPSTREAM_VERSION
RUN apk add --no-cache git
RUN git clone --depth 1 -b "$UPSTREAM_VERSION" https://github.com/ldez/traefik-certs-dumper /src
WORKDIR /src
# modules the scanner flags in upstream's release: newest version at every build (go.mod keeps the major)
RUN go get golang.org/x/net@latest golang.org/x/text@latest golang.org/x/crypto@latest google.golang.org/grpc@latest github.com/grpc-ecosystem/grpc-gateway/v2@latest \
 && go mod tidy
RUN CGO_ENABLED=0 go build -trimpath \
      -ldflags "-s -w -X github.com/ldez/traefik-certs-dumper/v2/cmd.version=${UPSTREAM_VERSION}" \
      -o /traefik-certs-dumper

FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
ARG UPSTREAM_VERSION
LABEL org.opencontainers.image.description="ldez/traefik-certs-dumper ${UPSTREAM_VERSION}, rebuilt weekly"
# upstream also installs git: nothing here uses it. jq: the NAS entrypoint waits for certificates with it
RUN apk upgrade --no-cache && apk add --no-cache ca-certificates tzdata jq
COPY --from=build /traefik-certs-dumper /usr/bin/traefik-certs-dumper
ENTRYPOINT ["/usr/bin/traefik-certs-dumper"]
