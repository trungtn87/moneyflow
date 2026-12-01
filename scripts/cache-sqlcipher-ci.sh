#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../apps/mobile"
version=$(awk '$0 == "  sqlite3:" { package=1; next }
  package && $1 == "version:" { gsub(/"/, "", $2); print $2; exit }' pubspec.lock)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
hashes="${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.dev/sqlite3-$version/lib/src/hook/asset_hashes.dart"

for target in "$@"; do
  filename="libsqlcipher.$target.so"
  digest=$(awk -F "'" -v filename="$filename" '$2 == filename { print $4; exit }' "$hashes")
  [[ $digest =~ ^[0-9a-f]{64}$ ]]
  cache=".dart_tool/hooks_runner/shared/sqlite3/build/download-${digest:0:8}"
  output="$cache/libsqlcipher.so"
  if [[ -f $output ]] && printf '%s  %s\n' "$digest" "$output" | sha256sum --check --status; then
    continue
  fi
  mkdir -p "$cache"
  partial=$(mktemp "$cache/asset.XXXXXXXX")
  trap 'rm -f "$partial"' EXIT
  # A fresh CDN request avoids cached redirects with expired release tokens.
  request_id="${GITHUB_RUN_ID:-local}-$(date +%s%N)"
  curl --fail --silent --show-error --location --retry 3 --retry-all-errors \
    --max-time 60 --output "$partial" \
    "https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-$version/$filename?moneyflow_ci=$request_id"
  printf '%s  %s\n' "$digest" "$partial" | sha256sum --check --status
  mv "$partial" "$output"
  trap - EXIT
done
