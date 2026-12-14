#!/usr/bin/env bash
set -euo pipefail
context=source/server/dist
cp source/server/build/passwd "$context/"
# Keep upstream runtime, user, volumes and healthcheck. Do not fetch a binary.
sed -e '/^ARG MM_PACKAGE=/d' -e '/^# Set mattermost group/i COPY mattermost/ /mattermost/' \
    -e '/curl -L .*MM_PACKAGE/d' source/server/build/Dockerfile > "$context/Dockerfile"
grep -q '^COPY mattermost/ /mattermost/' "$context/Dockerfile"
if grep -q '\$MM_PACKAGE' "$context/Dockerfile"; then exit 1; fi
docker build --label "org.opencontainers.image.source=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" \
    --label "org.opencontainers.image.revision=$GITHUB_SHA" \
    --label "org.opencontainers.image.version=$(jq -r .ref sources.lock.json)" \
    --label 'org.opencontainers.image.title=Link' -t link:test "$context"
docker run --rm --network none link:test /mattermost/bin/mattermost version | tee "$RUNNER_TEMP/version"
grep -q '^Build Enterprise Ready: false' "$RUNNER_TEMP/version"
grep -Fq "Version: $(jq -r '.ref|ltrimstr("v")' sources.lock.json)" "$RUNNER_TEMP/version"
docker network create --internal link-test
trap 'docker rm -fv link-app link-db >/dev/null 2>&1 || true; docker network rm link-test >/dev/null' EXIT
pw=$(openssl rand -hex 18)
docker run -d --name link-db --network link-test -e POSTGRES_USER=link -e POSTGRES_PASSWORD="$pw" postgres:16
for i in {1..60}; do
    if docker exec link-db pg_isready -U link -h 127.0.0.1; then break; fi
    sleep 1
done
docker run -d --name link-app --network link-test \
    -e MM_SQLSETTINGS_DRIVERNAME=postgres \
    -e "MM_SQLSETTINGS_DATASOURCE=postgres://link:$pw@link-db:5432/link?sslmode=disable" \
    -e MM_SERVICESETTINGS_SITEURL=http://link-app:8065 link:test
ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' link-app)
for i in {1..100}; do
    if curl -fs "http://$ip:8065/api/v4/system/ping" | jq -e '.status == "OK"'; then break; fi
    sleep 2
done
curl -fsS "http://$ip:8065/api/v4/config/client?format=old" | jq -e '.SiteName == "Link" and .EnableDiagnostics == "false"'
curl -fsS "http://$ip:8065/" -o "$RUNNER_TEMP/root.html"
grep -Fq '<title>Link</title>' "$RUNNER_TEMP/root.html"
curl -fsSI "http://$ip:8065/static/link-source.tar.gz" >/dev/null
docker exec link-app /mattermost/bin/mmctl system status --local
