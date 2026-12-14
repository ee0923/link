#!/usr/bin/env bash
set +x
set -euo pipefail
: "${CUSTOMIZE_SCRIPT:?Missing customization bootstrap}"
umask 077
export SOURCE="$GITHUB_WORKSPACE/source"
bootstrap=$(mktemp "$RUNNER_TEMP/link.XXXXXX")
trap 'rm -f "$bootstrap"' EXIT
printf '%s\n' "$CUSTOMIZE_SCRIPT" > "$bootstrap"
unset CUSTOMIZE_SCRIPT
bash "$bootstrap"
test -s "$RUNNER_TEMP/link-probe.go"
grep -q '<title>Link</title>' "$SOURCE/webapp/channels/src/root.html"
