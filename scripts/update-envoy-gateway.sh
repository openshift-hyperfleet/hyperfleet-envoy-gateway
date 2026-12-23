#!/usr/bin/env bash
# Move the envoy-gateway submodule to a release tag and update every pin of that release.
# Usage: scripts/update-envoy-gateway.sh v1.9.N
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

die() { echo "ERROR: $*" >&2; exit 1; }

TAG=${1:-}
[[ "$TAG" =~ ^v1\.9\.[0-9]+$ ]] || die "VERSION must be a v1.9.x release tag, for example v1.9.5 (see \"Version rule\" in README.md)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

git -C envoy-gateway fetch --quiet origin "refs/tags/$TAG:refs/tags/$TAG"
tag_object=$(git -C envoy-gateway rev-parse "refs/tags/$TAG")
commit=$(git -C envoy-gateway rev-parse "refs/tags/$TAG^{commit}")
[ "$(git -C envoy-gateway show "$commit:VERSION")" = "$TAG" ] || die "VERSION in the upstream source is not $TAG"

git -C envoy-gateway checkout --quiet --detach "$commit"

# replace <file> <expected matches> <pattern> <replacement>
replace() {
    [ "$(grep -cE "$3" "$1")" = "$2" ] || die "$1: expected $2 lines that match: $3"
    sed -E "s~$3~$4~" "$1" > "$WORK/new"
    cat "$WORK/new" > "$1"
}
replace Dockerfile 2 '^ARG APP_VERSION=.*' "ARG APP_VERSION=\"${TAG#v}\""
replace Dockerfile 1 '^ARG EG_COMMIT=.*' "ARG EG_COMMIT=\"$commit\""
replace README.md 1 '^\| Envoy Gateway \| .*' "| Envoy Gateway | \`$TAG\`, tag object \`$tag_object\`, commit \`$commit\` |"

echo "envoy-gateway is at $TAG ($commit). Build the image before you commit, and test it with the gateway before a consumer uses it (see README.md)."
