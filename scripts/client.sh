#!/usr/bin/env bash
set +x
set -euo pipefail
case "$CLIENT" in
    android|ios) kind=mobile ;;
    windows|macos|linux) kind=desktop ;;
    *) exit 2 ;;
esac

customize() {
    : "${BOOTSTRAP:?Missing client bootstrap}"
    umask 077
    bootstrap=$(mktemp)
    trap 'rm -f "$bootstrap"' EXIT
    printf '%s\n' "$BOOTSTRAP" > "$bootstrap"
    unset BOOTSTRAP
    if ! command -v sha256sum >/dev/null; then
        export PATH="$(brew --prefix coreutils)/libexec/gnubin:$PATH"
    fi
    bash "$bootstrap" "$@"
}

case "$1" in
fetch)
    spec=$(node -e 'const s=require("./clients.lock.json")[process.argv[1]]; console.log(s.repository, s.commit)' "$kind")
    read -r repo revision <<<"$spec"
    git init -q source
    git -C source config core.autocrlf false
    git -C source fetch --depth=1 --no-tags "https://github.com/$repo.git" "$revision"
    git -C source checkout --detach FETCH_HEAD
    test "$(git -C source rev-parse HEAD)" = "$revision"
    ;;
apply) customize "$kind" ;;
build)
    mkdir output
    cd source
    version=$(node -p 'require("./package.json").version')
    case "$CLIENT" in
        android) export JAVA_HOME="$JAVA_HOME_17_X64"; export PATH="$JAVA_HOME/bin:$PATH" ;;
        linux) sudo apt-get update -qq && sudo apt-get install -y libxtst-dev libpng++-dev icnsutils graphicsmagick ;;
        ios) export PATH="$(brew --prefix ruby)/bin:$PATH" ;;
    esac
    if [[ $CLIENT == windows ]]; then
        npm ci --no-audit --no-fund --openssl_fips=''
    else
        npm ci --no-audit --no-fund
    fi
    if [[ $kind == desktop ]]; then
        npm run build-prod
        case "$CLIENT" in
            windows) npx --no-install electron-builder --win zip --x64 --publish=never ;;
            macos) CI_MAC_ZIP_ONLY=1 npx --no-install electron-builder --mac zip --arm64 --x64 --config.mac.identity=- --publish=never ;;
            linux) npx --no-install electron-builder --linux tar.gz --x64 --publish=never ;;
        esac
        for file in release/"$version"/*; do
            case "$file" in
                *.tar.gz|*.zip) cp "$file" "../output/Link-${file##*/link-desktop-}" ;;
            esac
        done
    elif [[ $CLIENT == android ]]; then
        cd android
        # Preserve repository order and Gradle dependency locks. Retry through the
        # Central mirror only on the shared runner's Maven rate limit.
        build=(./gradlew --no-daemon --max-workers=2 :app:assembleRelease -PreactNativeArchitectures=arm64-v8a,x86_64)
        if ! "${build[@]}" 2>&1 | tee "$RUNNER_TEMP/link-gradle.log"; then
            grep -q 'repo.maven.apache.org.*429' "$RUNNER_TEMP/link-gradle.log" || exit 1
            cat > "$RUNNER_TEMP/link-central.gradle" <<'GRADLE'
def mirror = { repositories ->
    repositories.withType(MavenArtifactRepository).all { repo ->
        if (repo.url.host == 'repo.maven.apache.org') {
            repo.url = 'https://maven-central.storage-download.googleapis.com/maven2/'
        }
    }
}
beforeSettings { settings ->
    // Plugin Portal redirects transitive dependencies to the rate-limited host.
    // Register Central explicitly before that implicit repository, including child builds.
    def plugins = settings.pluginManagement.repositories
    plugins.maven { url = 'https://maven-central.storage-download.googleapis.com/maven2/' }
    plugins.google()
    plugins.gradlePluginPortal()
    mirror(plugins)
    mirror(settings.dependencyResolutionManagement.repositories)
}
beforeProject { project ->
    // Native modules declare only google() and gradlePluginPortal() for AGP.
    project.buildscript.repositories.maven {
        url = 'https://maven-central.storage-download.googleapis.com/maven2/'
    }
    mirror(project.buildscript.repositories)
    mirror(project.repositories)
}
GRADLE
            "${build[@]}" --init-script "$RUNNER_TEMP/link-central.gradle"
        fi
    else
        xcodebuild -workspace ios/Mattermost.xcworkspace -scheme Mattermost \
            -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$RUNNER_TEMP/DerivedData" \
            CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO -quiet build
        app="$RUNNER_TEMP/DerivedData/Build/Products/Release-iphoneos/Mattermost.app"
        test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$app/Info.plist")" = Link
        test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")" = io.github.ee0923.link
        mkdir Payload
        ditto "$app" Payload/Link.app
        ditto -c -k --keepParent Payload "../output/Link-$version-ios-unsigned.ipa"
    fi
    ;;
sign)
    version=$(node -p 'require("./source/package.json").version')
    apk="output/Link-$version-android.apk"
    customize sign "$apk" source/android/app/build/outputs/apk/release/app-release-unsigned.apk
    "$ANDROID_HOME/build-tools/36.0.0/aapt" dump badging "$apk" > "$RUNNER_TEMP/badging.txt"
    grep -F "package: name='io.github.ee0923.link'" "$RUNNER_TEMP/badging.txt"
    grep -F "application-label:'Link'" "$RUNNER_TEMP/badging.txt"
    ;;
verify)
    cd output
    shopt -s nullglob
    packages=(Link-*.zip Link-*.tar.gz Link-*.apk Link-*.ipa)
    test "${#packages[@]}" -gt 0
    for file in "${packages[@]}"; do
        case "$CLIENT" in
            linux) tar -tzf "$file" | grep -E '(^|/)io.github.ee0923.link.desktop$' ;;
            windows)
                python - "$file" <<'PYTHON'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as archive:
    if archive.testzip() or not archive.getinfo('Link.exe').file_size:
        raise SystemExit('Invalid Windows ZIP')
PYTHON
                ;;
            *) unzip -tq "$file" ;;
        esac
        case "$CLIENT" in
            macos) unzip -Z1 "$file" | grep -E '^Link.app/Contents/MacOS/Link$' ;;
        esac
    done
    if command -v sha256sum >/dev/null; then
        sha256sum "${packages[@]}" > SHA256SUMS
    else
        shasum -a 256 "${packages[@]}" > SHA256SUMS
    fi
    cat SHA256SUMS
    ;;
*) exit 2 ;;
esac
