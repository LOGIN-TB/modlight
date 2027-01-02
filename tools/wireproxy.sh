#!/usr/bin/env bash
#
# Fetches wireproxy for the Mac app: WireGuard in user space, for ModLight Cloud's tunnel. The same
# version as in server/Dockerfile. The maker's universal binary, pinned by its SHA-256; nothing is
# downloaded when it is already there.
#
#   tools/wireproxy.sh        # writes apps/mac/Vendor/wireproxy
#
# Needed before `xcodegen generate`. To update: change the version here and in server/Dockerfile and
# take the new sum from the release's checksums.txt.
set -euo pipefail

version="v1.1.3"
archive_sha="7d55581d0310afe6b882717e6e6d5abf86cad05b9f5de63d0bb5133ba9da0cee"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
vendor="$root/apps/mac/Vendor"
stamp="$vendor/wireproxy.version"

if [[ -x "$vendor/wireproxy" && "$(cat "$stamp" 2>/dev/null)" == "$version $(shasum -a 256 "$vendor/wireproxy" | cut -d' ' -f1)" ]]; then
  echo "wireproxy $version is there"
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 3 -o "$work/wireproxy.tar.gz" \
  "https://github.com/windtf/wireproxy/releases/download/$version/wireproxy_darwin_all.tar.gz"
echo "$archive_sha  $work/wireproxy.tar.gz" | shasum -a 256 -c - >/dev/null \
  || { echo "wireproxy $version: the checksum does not match, nothing was installed" >&2; exit 1; }
tar -xzf "$work/wireproxy.tar.gz" -C "$work" wireproxy
mkdir -p "$vendor"
install -m 755 "$work/wireproxy" "$vendor/wireproxy"
echo "$version $(shasum -a 256 "$vendor/wireproxy" | cut -d' ' -f1)" > "$stamp"
echo "wireproxy $version installed"
