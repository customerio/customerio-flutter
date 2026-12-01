#!/usr/bin/env bash
# Checks which optional modules ios/customer_io/Package.swift links, by building it with SwiftPM in Flutter's layout:
# the plugin reached through <app>/ios/Flutter/ephemeral/Packages/.packages/customer_io, a symlink into a pub cache, as
# a dependency of a package outside the app, and built from / without PWD, as Xcode opened from the Dock builds it.
# customerio-ios and the plugin's sources are stand-ins: a local repository with the same products (no network), and a
# file that warns for each optional module it can import.
# Usage: scripts/test_package_swift_modules.sh (needs Xcode's Swift and git)
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
manifest="$repo/ios/customer_io/Package.swift"
pin=$(sed -nE 's/.*customerio-ios\.git", exact: "([^"]+)".*/\1/p' "$manifest")
work=$(mktemp -d "${TMPDIR:-/tmp}/package-swift-modules.XXXXXX")
trap 'rm -rf "$work"' EXIT

swift_package() { # <dir> <name> <product>... : a package with one empty library target per product
  local dir=$1 name=$2
  shift 2
  mkdir -p "$dir"
  {
    echo '// swift-tools-version: 5.9'
    echo 'import PackageDescription'
    echo "let package = Package(name: \"$name\", products: ["
    for product in "$@"; do echo "  .library(name: \"$product\", targets: [\"$product\"]),"; done
    echo '], targets: ['
    for product in "$@"; do echo "  .target(name: \"$product\"),"; done
    echo '])'
  } > "$dir/Package.swift"
  for product in "$@"; do
    mkdir -p "$dir/Sources/$product"
    echo 'public let stub = 0' > "$dir/Sources/$product/Stub.swift"
  done
}

optional=(Location LocationGeofence LiveActivities)
swift_package "$work/customerio-ios" customerio-ios DataPipelines MessagingInApp MessagingPushFCM CioFirebaseWrapper \
  MessagingInbox "${optional[@]}" LiveActivities_Attributes LiveActivities_Templates
git -C "$work/customerio-ios" init -q
git -C "$work/customerio-ios" add -A
git -C "$work/customerio-ios" -c user.name=test -c user.email=test@example.com commit -qm stand-in
git -C "$work/customerio-ios" tag "$pin"

failures=0

# check <case> <expected modules> <app gradle.properties|-> [<gradle.properties two folders above the app>] [-- env...]
check() {
  local name=$1 expected=$2 app_properties=$3 parent_properties=${4:-}
  shift $(($# < 4 ? $# : 4))
  [[ ${1:-} == -- ]] && shift
  local root="$work/$name" app="$work/$name/repo/apps/app"
  local plugin="$root/pub-cache/customer_io/ios/customer_io"
  local packages="$app/ios/Flutter/ephemeral/Packages/.packages"

  mkdir -p "$plugin/Sources/customer_io" "$packages"
  cp "$manifest" "$plugin/Package.swift"
  for module in "${optional[@]}"; do
    printf '#if canImport(%s)\n#warning("links %s")\n#endif\n' "$module" "$module"
  done > "$plugin/Sources/customer_io/Modules.swift"
  ln -s "$plugin" "$packages/customer_io"
  swift_package "$packages/FlutterFramework" FlutterFramework FlutterFramework
  if [[ $app_properties != - ]]; then
    mkdir -p "$app/android"
    printf '%s\n' "$app_properties" > "$app/android/gradle.properties"
  fi
  if [[ -n $parent_properties ]]; then
    mkdir -p "$root/repo/android"
    printf '%s\n' "$parent_properties" > "$root/repo/android/gradle.properties"
  fi

  # Like Flutter's generated workspace package, but outside the app, so only the plugin's own path leads to it.
  mkdir -p "$root/workspace/Sources/Workspace"
  echo 'public let stub = 0' > "$root/workspace/Sources/Workspace/Stub.swift"
  cat > "$root/workspace/Package.swift" <<EOF
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Workspace", dependencies: [.package(name: "customer_io", path: "$packages/customer_io")],
  targets: [.target(name: "Workspace", dependencies: [.product(name: "customer-io", package: "customer_io")])])
EOF
  swift package --package-path "$root/workspace" config set-mirror \
    --original https://github.com/customerio/customerio-ios.git --mirror "$work/customerio-ios"

  local output linked
  # Only the case's own variables: none inherited from the shell running the test.
  if ! output=$(cd / && env -u PWD -u CIO_LOCATION -u CIO_GEOFENCE -u CIO_LIVE_ACTIVITIES "$@" \
      swift build --package-path "$root/workspace" --scratch-path "$root/build" --manifest-cache none \
      --target customer_io 2>&1); then
    echo "FAIL $name: the build failed"
    echo "$output"
    failures=$((failures + 1))
    return
  fi
  linked=$({ grep -oE 'links [A-Za-z]+' <<< "$output" || true; } | sed 's/links //' | sort -u | paste -sd ' ' -)
  if [[ $linked == "$expected" ]]; then
    echo "ok   $name: ${linked:-none}"
  else
    echo "FAIL $name: links '${linked:-none}', expected '${expected:-none}'"
    failures=$((failures + 1))
  fi
}

check app-switches 'LiveActivities Location' \
  $'customerio_location_enabled=true\ncustomerio_live_activities_enabled=true'
check geofence-implies-location 'Location LocationGeofence' 'customerio_geofence_enabled=true'
# A monorepo whose root has an android/gradle.properties: the app's own file decides, even without the keys.
check monorepo-root-is-ignored '' 'org.gradle.jvmargs=-Xmx4g' \
  $'customerio_location_enabled=true\ncustomerio_live_activities_enabled=true'
check environment-variable-without-the-key 'Location' 'org.gradle.jvmargs=-Xmx4g' '' -- CIO_LOCATION=true
# An iOS-only app has no android/gradle.properties: a file above it isn't the app's, so only the variables count.
check ios-only-app-ignores-a-file-above-it '' - 'customerio_location_enabled=true'
check ios-only-app-uses-the-environment 'Location' - 'customerio_location_enabled=false' -- CIO_LOCATION=true
check gradle-properties-over-environment '' 'customerio_location_enabled=false' '' -- CIO_LOCATION=true

if ((failures)); then
  echo "$failures case(s) failed"
  exit 1
fi
