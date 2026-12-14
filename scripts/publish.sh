#!/usr/bin/env bash
set +x
set -euo pipefail
image="ghcr.io/${GITHUB_REPOSITORY,,}"
version=$(jq -er '.ref|ltrimstr("v")' sources.lock.json)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
export DOCKER_CONFIG
DOCKER_CONFIG=$(mktemp -d)
trap 'docker logout ghcr.io >/dev/null 2>&1 || true; rm -rf "$DOCKER_CONFIG"' EXIT
printf '%s' "${GH_TOKEN:?Missing package token}" | docker login ghcr.io --username "$GITHUB_ACTOR" --password-stdin
unset GH_TOKEN
case "$1" in
push)
    test "$(docker image inspect --format '{{.Architecture}}' link:test)" = "$ARCH"
    tag="$image:build-$GITHUB_RUN_ID-$ARCH"
    docker tag link:test "$tag"
    docker push "$tag"
    ;;
index)
    docker buildx imagetools create --tag "$image:$version" --tag "$image:latest"     \
    "$image:build-$GITHUB_RUN_ID-amd64" "$image:build-$GITHUB_RUN_ID-arm64"
    for tag in "$version" latest; do
        docker buildx imagetools inspect "$image:$tag" --format '{{json .Manifest}}' > "$RUNNER_TEMP/$tag.json"
        jq -e '[.manifests[].platform | select(.os=="linux") | .architecture] | sort == ["amd64","arm64"]' "$RUNNER_TEMP/$tag.json"
        jq -er '.digest | select(test("^sha256:[0-9a-f]{64}$"))' "$RUNNER_TEMP/$tag.json" | tee -a "$GITHUB_STEP_SUMMARY"
    done
    test "$(jq -r .digest "$RUNNER_TEMP/latest.json")" = "$(jq -r .digest "$RUNNER_TEMP/$version.json")"
    ;;
*) exit 2 ;;
esac
