#!/usr/bin/env bash
set -euo pipefail
# Archive only tracked source, before any dependencies, test inputs or generated assets.
git -C source add -u -- server webapp
tree=$(git -C source write-tree)
git -C source archive --format=tar --prefix=link/ "$tree" server webapp i18n api LICENSE.txt NOTICE.txt README.md .nvmrc > "$RUNNER_TEMP/link-source.tar"
tar --transform='s,^,link/build-kit/,' -rf "$RUNNER_TEMP/link-source.tar" scripts sources.lock.json customize.sha256 .github/workflows/build.yml
gzip -1 "$RUNNER_TEMP/link-source.tar"

cd source/webapp
[[ "$(node -v)" == "v$(cat ../.nvmrc)" ]]
npm_version=$(node -p 'require("./package.json").engines.npm')
if [[ $(npm -v) != "$npm_version" ]]; then npm install -g "npm@$npm_version" --no-audit --no-fund; fi
npm ci --include=dev --no-audit --no-fund
npm run build
grep -Fq '<title>Link</title>' channels/dist/root.html
test -s channels/dist/manifest.json
jq -e '.name == "Link" and .short_name == "Link"' channels/dist/manifest.json
