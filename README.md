# hyperfleet-envoy-gateway

Konflux build of the Envoy Gateway controller image for HyperFleet, from the upstream source pinned as a git submodule.

The image runs three roles from one binary: the Envoy Gateway controller (`server`), the certgen Job (`certgen`) and the shutdown-manager container in each proxy pod (`envoy shutdown-manager`). The proxy is a separate image, the unchanged OSSM `istio-proxyv2-rhel9`. This repository does not build it.

## Pinned versions

| Item | Pin |
| --- | --- |
| Envoy Gateway | `v1.9.5`, tag object `4f5cfe1f09add46a21f5baf9f9cf35c669cf3197`, commit `938778b2b0c24dcdeea07a5e0b60ee6a587a512e` |
| Envoy minor that Envoy Gateway v1.9 targets | 1.39 |
| OSSM proxy | `registry.redhat.io/openshift-service-mesh/istio-proxyv2-rhel9@sha256:ae0042b86a8eb4cbf5c784f24a4ddebfff23e69e972f812aa31f30e800f68954` (1.31.4, OSSM 3.5, Envoy 1.39.7-dev) |
| Builder image | `registry.access.redhat.com/ubi9/go-toolset:9.9-1797545153` |

The submodule path is `envoy-gateway`. `.gitmodules` follows the `release/v1.9` branch, and the gitlink holds the tag commit.

## Build

```bash
git clone --recurse-submodules https://github.com/openshift-hyperfleet/hyperfleet-envoy-gateway.git
cd hyperfleet-envoy-gateway
make image IMAGE_REGISTRY=localhost IMAGE_NAME=hf-envoy-gateway IMAGE_TAG=local
```

`make image` builds for `linux/amd64`. Set `PLATFORM=linux/arm64` for a local image on an arm64 machine. `make help` lists the other targets.

The `Makefile` builds the upstream `cmd/envoy-gateway` package with `go build -overlay`. The overlay adds `overlay/fips.go` to that package, so the submodule stays unchanged. The `Dockerfile` stops the build when:

- `APP_VERSION` differs from `envoy-gateway/VERSION` without the leading `v`;
- the binary lacks `GOFIPS140=v1.0.0`;
- the binary lacks a compiled `fips140=on`, or has `fips140ems=0`;
- the binary does not start with `GOLANG_FIPS=1`.

The image label `version` is `APP_VERSION`, so the release tags follow the upstream release.

Check the result:

```bash
podman run --rm localhost/hf-envoy-gateway:local version
podman run --rm localhost/hf-envoy-gateway:local certgen --help
podman run --rm localhost/hf-envoy-gateway:local envoy shutdown-manager --help
```

The first command prints `ENVOY_GATEWAY_VERSION` and `GIT_COMMIT_ID` with the version and commit from the table above. The others exit with code 0.

## Release

A merge to `main` runs the Konflux PipelineRun `hyperfleet-envoy-gateway-on-push` (`.tekton/hyperfleet-envoy-gateway-push.yaml`). The build is hermetic: it prefetches the Go modules of `envoy-gateway` and builds without network access.

The `hyperfleet` release plan releases each build automatically. It publishes `quay.io/redhat-services-prod/hyperfleet-tenant/hyperfleet/hyperfleet-envoy-gateway` with the tags `<version>`, `<version>-<timestamp>`, the Git commit SHA and `latest`. Read the digest of a build:

```bash
skopeo inspect --format '{{.Digest}}' docker://quay.io/redhat-services-prod/hyperfleet-tenant/hyperfleet/hyperfleet-envoy-gateway:<tag>
```

Consumers pin the digest, never a tag.

## Track vulnerabilities

Watch these sources:

- Upstream Envoy Gateway security advisories, and `envoy-gateway/release-notes/v1.9.*.yaml` after each submodule update.
- The scan tasks of the push pipeline: `roxctl-scan`, `clamav-scan` and `sast-snyk-check`.
- Red Hat vulnerability scanning of released images, which the release pipeline enables through Pyxis registration.
- MintMaker pull requests for the base images in the `Dockerfile`.
- OSSM advisories for the proxy image. The proxy Envoy gets fixes only through new OSSM releases.

Fix targets: 1 working day for a Blocker or Critical CVE, 2 working days for other issues, as in the HyperFleet [Konflux release pipeline design](https://github.com/openshift-hyperfleet/architecture/blob/main/hyperfleet/docs/release/konflux-release-pipeline-design.md).

For a CVE in the controller:

1. Update the pinned source (next section) when upstream has a fixed `v1.9.x` tag.
2. For a CVE in a base image, merge the MintMaker pull request that updates the builder tag. The runtime image uses `ubi9/ubi-minimal:latest`, so each new build takes the current image.
3. Merge to `main`. Konflux builds and releases a new digest.
4. Test the new digest with the gateway (see "Test an image change").
5. Update the pin of this image in the consumer, the hyperfleet-operator bundle, then close the CVE.

## Update the pinned source

1. Move the submodule and every pin to the new release:

   ```bash
   make update-envoy-gateway VERSION=v1.9.N
   ```

   The command checks out the tag in `envoy-gateway` and updates the version and commit in the `Dockerfile` and the pins in this file. It accepts only `v1.9.x` tags (see "Version rule").
2. Build the image (see "Build") and test it (see "Test an image change").
3. Commit `envoy-gateway`, `Dockerfile` and `README.md` together.
4. Run `make verify-envoy-gateway`. It fails when the committed submodule or a pin is not the upstream release. The Konflux build cannot check this, because its build context has no git metadata.

MintMaker can open pull requests that move the submodule to a newer commit of `release/v1.9`. Close them. Such a commit is usually not a release: `envoy-gateway/VERSION` stays at the last tag, and the image would carry unreleased upstream code under that tag's version. `make verify-envoy-gateway` fails on these pull requests. Take a new release with `make update-envoy-gateway`.

## Pick up OSSM fixes

1. Find the new `istio-proxyv2-rhel9` manifest-list digest in the Red Hat catalog.
2. Check its Envoy minor:

   ```bash
   podman run --rm --entrypoint envoy registry.redhat.io/openshift-service-mesh/istio-proxyv2-rhel9@sha256:<digest> --version
   ```

   The output has the form `envoy  version: <commit>/<Envoy version>/<Istio version>/RELEASE/OpenSSL`.
3. Continue only when the Envoy minor is 1.39 (see "Version rule").
4. Replace the digest in the table above.
5. Test the new digest with the gateway (see "Test an image change").
6. Update the pin of the proxy image in the hyperfleet-operator bundle.

## Version rule

Each Envoy Gateway minor targets one Envoy minor. Envoy Gateway v1.9.x pairs with Envoy 1.39, which OSSM 3.5 ships. Move to Envoy Gateway v1.10 only when OSSM ships an Envoy 1.40 proxy ([ADR-0044](https://github.com/openshift-hyperfleet/architecture/blob/main/hyperfleet/adrs/0044-gateway-operand-image-sourcing.md)). Each change of either image needs a gateway test.

## Test an image change

This repository checks only the pins, the upstream unit tests and the image build. It does not test the image with the HyperFleet gateway.

Before a consumer pins a new controller or OSSM proxy digest, run the gateway checks with both images. Use an amd64 cluster. The planned place for them is the gateway test in [hyperfleet-infra](https://github.com/openshift-hyperfleet/hyperfleet-infra) (`make check-gateway-e2e`), with HYPERFLEET-1990. Until then, use the 27 checks from HYPERFLEET-2011 and attach the result to the ticket for the image change.
