#!/usr/bin/env bash
set -euo pipefail

if [[ -n "${VERSION:-}" ]]; then
  version="$VERSION"
else
  version=$(./scripts/bump_version.sh)
fi

echo "Building version: $version"
flutter clean
flutter pub get
flutter build apk --release --split-per-abi

out_dir="build/app/outputs/flutter-apk"
for f in "$out_dir"/app-*-release.apk; do
  base=$(basename "$f")
  abi=${base#app-}
  abi=${abi%-release.apk}
  new_name="glink_smart_mailbox-v${version}-${abi}.apk"
  mv "$f" "$out_dir/$new_name"
  echo "Generated: $out_dir/$new_name"
done
