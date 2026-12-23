ARG BASE_IMAGE=registry.access.redhat.com/ubi9/ubi-minimal:latest

FROM registry.access.redhat.com/ubi9/go-toolset:9.9-1797545153 AS builder

# Envoy Gateway release in the envoy-gateway submodule, without the leading v.
ARG APP_VERSION="1.9.5"
# Commit of that release tag. The build context has no git metadata, so the binary cannot read it.
ARG EG_COMMIT="938778b2b0c24dcdeea07a5e0b60ee6a587a512e"

# Create /build as root and hand it to the non-root build user.
USER root
WORKDIR /build
RUN chown 1001:0 /build
USER 1001

COPY --chown=1001:0 envoy-gateway/go.mod envoy-gateway/go.sum envoy-gateway/
RUN --mount=type=cache,target=/opt/app-root/src/go/pkg/mod,uid=1001 \
    cd envoy-gateway && GOTOOLCHAIN=local go mod download

COPY --chown=1001:0 . .

# The image label and release tags come from APP_VERSION; stop if it is not the submodule's release.
RUN test "v${APP_VERSION}" = "$(cat envoy-gateway/VERSION)" || { echo "APP_VERSION ${APP_VERSION} does not match envoy-gateway/VERSION $(cat envoy-gateway/VERSION)"; exit 1; }

# Build the binary with FIPS mode on:
# - GOFIPS140=v1.0.0: use Go's FIPS-certified crypto module.
# - fips tag: include overlay/fips.go, which turns FIPS mode on.
# - no_openssl tag: use Go's own crypto; Red Hat Go's OpenSSL backend crashes on FIPS nodes with FIPS mode on.
RUN --mount=type=cache,target=/opt/app-root/src/go/pkg/mod,uid=1001 \
    --mount=type=cache,target=/opt/app-root/src/.cache/go-build,uid=1001 \
    GOOS=linux GOFIPS140=v1.0.0 GOTOOLCHAIN=local EG_COMMIT=${EG_COMMIT} \
    make build GOFLAGS="-trimpath -tags=fips,no_openssl"

# Stop the build if the binary is not FIPS-ready. GOLANG_FIPS=1 makes Red Hat Go act as on a FIPS node.
RUN go version -m /build/bin/envoy-gateway | grep -Eq 'GOFIPS140=v1[.]0[.]0(-[[:xdigit:]]+)?$' || { echo "FIPS check FAILED: missing GOFIPS140=v1.0.0"; exit 1; }
RUN go version -m /build/bin/envoy-gateway \
    | grep -E '^[[:space:]]*build[[:space:]]+DefaultGODEBUG=([^,]*,)*fips140=on(,|$)' \
    | grep -Ev 'DefaultGODEBUG=([^,]*,)*fips140ems=0(,|$)' \
    || { echo "FIPS check FAILED: require fips140=on without fips140ems=0"; exit 1; }
RUN GOLANG_FIPS=1 /build/bin/envoy-gateway --help >/dev/null || { echo "FIPS check FAILED: binary does not start in FIPS mode"; exit 1; }

# Runtime stage
FROM ${BASE_IMAGE}

# Envoy Gateway keeps its Wasm cache here; upstream's image creates it world-writable.
RUN mkdir -p /var/lib/eg && chmod 0777 /var/lib/eg
COPY --from=builder /build/bin/envoy-gateway /usr/local/bin/envoy-gateway
COPY --from=builder /build/envoy-gateway/LICENSE /licenses/LICENSE

USER 65532:65532

ENTRYPOINT ["/usr/local/bin/envoy-gateway"]

ARG APP_VERSION="1.9.5"
LABEL name="hyperfleet-envoy-gateway" \
      vendor="Red Hat, Inc." \
      version="${APP_VERSION}" \
      summary="Envoy Gateway controller for HyperFleet" \
      description="Envoy Gateway controller, certgen and shutdown-manager, built from the upstream source with Go native FIPS 140-3"
