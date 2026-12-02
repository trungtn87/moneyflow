#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || ( $1 != --first-release && ! -f $1 ) ]]; then
  echo "Usage: $0 --first-release | /absolute/path/to/previous-distributed.apk" >&2
  exit 2
fi
package_id=vn.tnt.moneyflow
first_version=3
previous=
if [[ $1 != --first-release ]]; then
  previous=$(realpath "$1")
fi
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
: "${sdk:?Set ANDROID_HOME to the Android SDK directory}"
aapt2="$sdk/build-tools/36.0.0/aapt2"
apksigner="$sdk/build-tools/36.0.0/apksigner"
cd "$(dirname "$0")/../apps/mobile"
expected_cert=$(<android/release-signer.sha256)
if [[ ! $expected_cert =~ ^[0-9a-f]{64}$ ]]; then
  echo "android/release-signer.sha256 must contain the approved SHA-256 fingerprint." >&2
  exit 1
fi
export MONEYFLOW_RELEASE_CERT_SHA256="$expected_cert"

apk=build/app/outputs/flutter-apk/app-release.apk
if [[ $previous == "$(realpath -m "$apk")" ]]; then
  echo "Keep the previously distributed APK outside the build output directory." >&2
  exit 1
fi

verify_certificate() {
  local report actual
  report=$("$apksigner" verify --verbose --print-certs "$1") || return
  actual=$(sed -nE 's/^Signer #[0-9]+ certificate SHA-256 digest: ([[:xdigit:]]+)$/\1/p' <<< "$report")
  if [[ ${actual,,} != "$expected_cert" ]]; then
    echo "APK must have exactly one signer matching the approved SHA-256 certificate." >&2
    return 1
  fi
  printf '%s\n' "$report"
}

apk_package() {
  sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<< "$1"
}

apk_version() {
  sed -n "s/^package: .* versionCode='\([0-9]*\)'.*/\1/p" <<< "$1"
}

previous_version=0
if [[ -n $previous ]]; then
  verify_certificate "$previous"
  previous_metadata=$("$aapt2" dump badging "$previous")
  previous_version=$(apk_version "$previous_metadata")
  if [[ $(apk_package "$previous_metadata") != "$package_id" ||
        ! $previous_version =~ ^[0-9]+$ ]]; then
    echo "The previous APK must be a verified $package_id release with a versionCode." >&2
    exit 1
  fi
fi

build_args=()
if [[ -n ${MONEYFLOW_API_URL:-} ]]; then
  build_args+=(--dart-define="MONEYFLOW_API_URL=$MONEYFLOW_API_URL")
fi

flutter pub get --enforce-lockfile
flutter build apk --release --target-platform android-arm64 "${build_args[@]}"

verify_certificate "$apk"
metadata=$("$aapt2" dump badging "$apk")
package=$(apk_package "$metadata")
version=$(apk_version "$metadata")
if [[ $package != "$package_id" || ! $version =~ ^[0-9]+$ ]]; then
  echo "Release APK must have applicationId $package_id and a versionCode." >&2
  exit 1
fi
if [[ $1 == --first-release && $version != "$first_version" ]]; then
  echo "Only versionCode $first_version may use --first-release." >&2
  exit 1
fi
if (( 10#$version <= 10#$previous_version )); then
  echo "Release APK must increase the packaged versionCode." >&2
  exit 1
fi
if ! grep -Fxq "native-code: 'arm64-v8a'" <<< "$metadata"; then
  echo "Release APK must contain only the ARM64 ABI." >&2
  exit 1
fi

printf 'Package %s, versionCode %s\n' "$package" "$version"
sha256sum "$apk"
