#!/usr/bin/env bash
set -euo pipefail
cd source/server
test "$(go env GOARCH)" = "$ARCH"
go work init . ./public
make package-prep SKIP_SETUP_GO_WORK=true BUILD_ENTERPRISE=false
mkdir -p dist/mattermost/{bin,logs} privacyprobe
cp "$RUNNER_TEMP/link-probe.go" privacyprobe/main.go
model=github.com/mattermost/mattermost/server/public/model
flags="-s -w -X $model.BuildEnterpriseReady=false -X $model.BuildHash=$(git rev-parse HEAD) -X $model.BuildNumber=$GITHUB_RUN_NUMBER -X $model.BuildDate=$(date -u +%FT%TZ)"
go build -trimpath -tags production -ldflags "$flags" -o dist/mattermost/bin/ ./cmd/mattermost ./cmd/mmctl
go build -trimpath -tags production -ldflags '-s -w' -o "$RUNNER_TEMP/probe" ./privacyprobe
go mod verify
cp dist/mattermost/bin/mattermost "$RUNNER_TEMP/mattermost"
(cd "$RUNNER_TEMP"; sudo unshare --net bash -ec 'ip link set lo up; ./probe')
jq -e '.TeamSettings.SiteName == "Link" and .EmailSettings.SendPushNotifications == false and .LogSettings.EnableDiagnostics == false' dist/mattermost/config/config.json
cp "$RUNNER_TEMP/link-source.tar.gz" dist/mattermost/client/
cp ../LICENSE.txt dist/mattermost/
rm -f dist/mattermost/MIT-COMPILED-LICENSE.md
# Use the Calls version and verification key from the locked Team Edition tree.
calls=$(awk '/^PLUGIN_PACKAGES \+= mattermost-plugin-calls-v/{print $3}' Makefile)
[[ "$calls" =~ ^mattermost-plugin-calls-v[0-9.]+$ ]]
make package-plugins DIST_PATH_GENERIC=dist/mattermost PLUGIN_ARCH="linux-$ARCH" PLUGIN_PACKAGES="$calls"
