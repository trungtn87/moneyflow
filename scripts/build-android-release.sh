#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || ! -f ${1:-} ]]; then
  echo "Usage: $0 /absolute/path/to/previous-distributed.apk" >&2
  exit 2
fi
previous=$(realpath "$1")
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
: "${sdk:?Set ANDROID_HOME to the Android SDK directory}"
: "${MONEYFLOW_RELEASE_CERT_SHA256:?Set the approved certificate SHA-256 from the approved release record}"
aapt2="$sdk/build-tools/36.0.0/aapt2"
apksigner="$sdk/build-tools/36.0.0/apksigner"
expected_cert=${MONEYFLOW_RELEASE_CERT_SHA256//:/}
expected_cert=${expected_cert,,}
if [[ ! $expected_cert =~ ^[0-9a-f]{64}$ ]]; then
  echo "MONEYFLOW_RELEASE_CERT_SHA256 must be a SHA-256 certificate fingerprint." >&2
  exit 1
fi

cd "$(dirname "$0")/../apps/mobile"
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

verify_certificate "$previous"
previous_metadata=$("$aapt2" dump badging "$previous")
previous_package=$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<< "$previous_metadata")
previous_version=$(sed -n "s/^package: .* versionCode='\([0-9]*\)'.*/\1/p" <<< "$previous_metadata")

flutter pub get --enforce-lockfile
flutter build apk --release --target-platform android-arm64

verify_certificate "$apk"
metadata=$("$aapt2" dump badging "$apk")
package=$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<< "$metadata")
version=$(sed -n "s/^package: .* versionCode='\([0-9]*\)'.*/\1/p" <<< "$metadata")
if [[ -z $package || $package != "$previous_package" || ! $version =~ ^[0-9]+$ ||
      ! $previous_version =~ ^[0-9]+$ ]] || (( 10#$version <= 10#$previous_version )); then
  echo "APK must keep the previous applicationId and increase the packaged versionCode." >&2
  exit 1
fi
if ! grep -Fxq "native-code: 'arm64-v8a'" <<< "$metadata"; then
  echo "Release APK must contain only the ARM64 ABI." >&2
  exit 1
fi

printf 'Package %s, versionCode %s\n' "$package" "$version"
sha256sum "$apk"
