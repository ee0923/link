#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ! -e source && ! -L source ]] || { echo 'Source destination already exists' >&2; exit 1; }
commit=$(jq -er .commit sources.lock.json)
repository=$(jq -er .repository sources.lock.json)
[[ "$commit" =~ ^[0-9a-f]{40}$ ]]
[[ "$repository" == https://github.com/mattermost/mattermost.git ]]
git init source
git -C source remote add origin "$repository"
git -C source -c protocol.file.allow=never fetch --depth 1 origin "$commit"
git -C source checkout --detach FETCH_HEAD
[[ $(git -C source rev-parse HEAD) == "$commit" ]]
git -C source -c protocol.file.allow=never submodule update --init --recursive --depth 1
