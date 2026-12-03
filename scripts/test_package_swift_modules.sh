#!/usr/bin/env bash
# Checks which optional modules ios/customer_io/Package.swift links, by building it with SwiftPM in Flutter's layout:
# the plugin reached through <app>/ios/Flutter/ephemeral/Packages/.packages/customer_io, a symlink into a pub cache, as
# a dependency of a package outside the app, and built from / without PWD, as Xcode opened from the Dock builds it.
# customerio-ios and the plugin's sources are stand-ins: a local repository with the same products (no network), and a
# file that compiles only when it can import exactly the optional modules the case expects.
# Usage: scripts/test_package_swift_modules.sh (needs Xcode's Swift and git)
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
manifest="$repo/ios/customer_io/Package.swift"
pin=$(sed -nE 's/.*customerio-ios\.git", exact: "([^"]+)".*/\1/p' "$manifest")
work=$(mktemp -d "${TMPDIR:-/tmp}/package-swift-modules.XXXXXX")
trap 'rm -rf "$work"' EXIT
# SwiftPM leaves lock files in TMPDIR; keep them in the folder the trap removes.
export TMPDIR="$work/tmp"
mkdir -p "$TMPDIR"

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

optional=(Location LocationGeofence LiveActivities LiveActivities_Attributes LiveActivities_Templates)
swift_package "$work/customerio-ios" customerio-ios DataPipelines MessagingInApp MessagingPushFCM CioFirebaseWrapper \
  MessagingInbox "${optional[@]}"
git -C "$work/customerio-ios" init -q
git -C "$work/customerio-ios" add -A
git -C "$work/customerio-ios" -c user.name=test -c user.email=test@example.com -c commit.gpgSign=false \
  commit -qm stand-in
git -C "$work/customerio-ios" -c tag.gpgSign=false tag "$pin"

failures=0

# check <case> <expected modules> <app gradle.properties|-> <monorepo root gradle.properties|"">
#   <ios folder: in-app|elsewhere> [-- env...]
# The app is <case>/repo/apps/app. With "elsewhere", its ios folder is a symlink to <case>/repo/native-ios, and the
# package outside the app reaches the plugin through that folder's real path, as Xcode does.
check() {
  local name=$1 expected=$2 app_properties=$3 root_properties=$4 ios_folder=$5
  shift 5
  [[ ${1:-} == -- ]] && shift
  local root="$work/$name" app="$work/$name/repo/apps/app" ios="$work/$name/repo/apps/app/ios"
  local plugin="$root/pub-cache/customer_io/ios/customer_io"

  if [[ $ios_folder == elsewhere ]]; then
    ios="$root/repo/native-ios"
    mkdir -p "$app" "$ios"
    ln -s "$ios" "$app/ios"
  fi
  local packages="$ios/Flutter/ephemeral/Packages/.packages"
  mkdir -p "$plugin/Sources/customer_io" "$packages"
  printf 'FLUTTER_APPLICATION_PATH=%s\n' "$app" > "$ios/Flutter/Generated.xcconfig"
  cp "$manifest" "$plugin/Package.swift"
  for module in "${optional[@]}"; do
    if [[ " $expected " == *" $module "* ]]; then
      printf '#if !canImport(%s)\n#error("missing %s")\n#endif\n' "$module" "$module"
    else
      printf '#if canImport(%s)\n#error("unexpected %s")\n#endif\n' "$module" "$module"
    fi
  done > "$plugin/Sources/customer_io/Modules.swift"
  ln -s "$plugin" "$packages/customer_io"
  swift_package "$packages/FlutterFramework" FlutterFramework FlutterFramework
  if [[ $app_properties != - ]]; then
    mkdir -p "$app/android"
    printf '%s\n' "$app_properties" > "$app/android/gradle.properties"
  fi
  if [[ -n $root_properties ]]; then
    mkdir -p "$root/repo/android"
    printf '%s\n' "$root_properties" > "$root/repo/android/gradle.properties"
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

  local output
  # Only the case's own variables: none inherited from the shell running the test.
  if output=$(cd / && env -u PWD -u CIO_LOCATION -u CIO_GEOFENCE -u CIO_LIVE_ACTIVITIES "$@" \
      swift build --package-path "$root/workspace" --scratch-path "$root/build" --manifest-cache none \
      --target customer_io 2>&1); then
    echo "ok   $name: ${expected:-none}"
  else
    echo "FAIL $name: expected ${expected:-none}"
    echo "$output"
    failures=$((failures + 1))
  fi
}

switches=$'customerio_location_enabled=true\ncustomerio_live_activities_enabled=true'
# The monorepo root's file disagrees with what the app should get, and PWD points at it.
root_switches=$'customerio_location_enabled=false\ncustomerio_live_activities_enabled=true'

live_activities_and_location='LiveActivities LiveActivities_Attributes LiveActivities_Templates Location'

check app-switches "$live_activities_and_location" "$switches" '' in-app
check geofence-implies-location 'Location LocationGeofence' 'customerio_geofence_enabled=true' '' in-app
check ios-folder-elsewhere "$live_activities_and_location" "$switches" '' elsewhere
# The app's own file decides, and the variable fills in the key it doesn't set.
check app-file-in-a-monorepo 'Location' 'org.gradle.jvmargs=-Xmx4g' "$root_switches" in-app \
  -- PWD="$work/app-file-in-a-monorepo/repo" CIO_LOCATION=true
# An iOS-only app has no android/gradle.properties: a file above it isn't the app's, so only the variables count.
check ios-only-app 'Location' - "$root_switches" in-app -- PWD="$work/ios-only-app/repo" CIO_LOCATION=true
check gradle-properties-over-environment '' 'customerio_location_enabled=false' '' in-app -- CIO_LOCATION=true

# The file reads as it does for the Android build: Java's properties format, and Groovy's toBoolean() for the value.
# A key set to anything but true, y or 1 (trimmed, in any case), an empty value included, is off and the variable
# doesn't apply.
check empty-values-are-off '' $'customerio_location_enabled=\ncustomerio_live_activities_enabled' '' in-app \
  -- CIO_LOCATION=true CIO_LIVE_ACTIVITIES=true
# Java's trim() removes the characters up to U+0020 (here U+001F and U+0000), and not a no-break space (U+00A0).
values=$'customerio_location_enabled=Y\ncustomerio_live_activities_enabled= \\u001f1\\u0000\t\n'
values+=$'customerio_geofence_enabled=\\u00a0true'
check values-gradle-accepts "$live_activities_and_location" "$values" '' in-app
repeated=$'customerio_location_enabled=true\ncustomerio_live_activities_enabled=false\n'
repeated+=$'customerio_location_enabled=false\ncustomerio_live_activities_enabled=true'
check last-repeated-key-wins 'LiveActivities LiveActivities_Attributes LiveActivities_Templates' "$repeated" '' in-app
check colon-and-whitespace-separators "$live_activities_and_location" \
  $'customerio_location_enabled:true\n\f customerio_live_activities_enabled \t true' '' in-app
# A backslash at the end of a line continues it, unless another backslash escapes it or the line is a comment.
continued=$'# a comment \\\n! another comment \\\ncustomerio_location_enabled=tr\\\r\n    ue\n'
continued+=$'example.dir=C:\\\\\ncustomerio_live_activities_enabled=y\n'
continued+=$'customerio_geofence_enabled=false\\\ncustomerio_geofence_enabled=true'
check continued-lines "$live_activities_and_location" "$continued" '' in-app
# Escaped whitespace around a value decodes to whitespace, which the value's trim then removes.
check escapes "$live_activities_and_location" \
  $'customerio_location_enabled=\\t\\u0074rue\\r\\n\\f\ncustomerio\\_live_activities_enabled=\\y' '' in-app
# A malformed \uXXXX fails the Gradle build. Here the rest of the file still applies, and a value with one is off.
malformed=$'systemProp.example.path=C:\\users\\example\ncustomerio_location_enabled=true\n'
malformed+=$'customerio_geofence_enabled=false\ncustomerio_live_activities_enabled=true\\u000'
check malformed-escapes 'Location' "$malformed" '' in-app -- CIO_GEOFENCE=true CIO_LIVE_ACTIVITIES=true
# Gradle reads the file's bytes as ISO 8859-1, so other encodings don't stop it, and a byte order mark is part of the
# first key.
check latin-1-bytes 'Location' $'# Caf\xe9\ncustomerio_location_enabled=true' '' in-app
check byte-order-mark '' $'\xef\xbb\xbfcustomerio_location_enabled=true' '' in-app

if ((failures)); then
  echo "$failures case(s) failed"
  exit 1
fi
