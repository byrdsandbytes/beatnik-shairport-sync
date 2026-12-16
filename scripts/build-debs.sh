#!/bin/sh
# Builds the Beatnik Debian packages of Shairport Sync and NQPTP, the upstream versions
# pinned in SHAIRPORT_SYNC_VERSION and NQPTP_VERSION, with the packaging in packaging/.
# Releases are made by .github/workflows/build.yml, which sets DEB_REVISION from the tag.
#
# The packages are built for the Debian release and architecture this script runs on.
# Beatnik devices run Raspberry Pi OS Bookworm (arm64), so run it in a Bookworm container
# on an arm64 machine (Apple Silicon Mac, arm64 CI runner):
#   docker run --rm -v "$PWD":/src -w /src debian:bookworm scripts/build-debs.sh
#
# Usage: scripts/build-debs.sh [out-dir]
#   out-dir  where the .deb files go (default: <repo>/out)
# Env: DEB_REVISION  Debian revision appended to the upstream version (default: 0+beatnik1)
set -eu

REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
OUT_DIR=${1:-$REPO_DIR/out}
DEB_REVISION=${DEB_REVISION:-0+beatnik1}
SPS_VERSION=$(tr -d '[:space:]' < "$REPO_DIR/SHAIRPORT_SYNC_VERSION")
NQPTP_VERSION=$(tr -d '[:space:]' < "$REPO_DIR/NQPTP_VERSION")

if [ "$(id -u)" -eq 0 ]; then SUDO=; else SUDO=sudo; fi
export DEBIAN_FRONTEND=noninteractive

# The Build-Depends field of a debian/control file, as one line for apt-get satisfy
build_deps() {
  awk '/^Build-Depends:/ { in_field = 1; sub(/^Build-Depends:/, "") }
       in_field && /^[A-Za-z-]+:/ { in_field = 0 }
       in_field { printf "%s", $0 }' "$1"
}

echo "==> Installing build tools and dependencies"
$SUDO apt-get update -qq
$SUDO apt-get install -y -qq --no-install-recommends ca-certificates curl build-essential devscripts >/dev/null
$SUDO apt-get satisfy -y -qq --no-install-recommends \
  "$(build_deps "$REPO_DIR/packaging/shairport-sync/debian/control")" \
  "$(build_deps "$REPO_DIR/packaging/nqptp/debian/control")" >/dev/null

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT_DIR"
CODENAME=$(. /etc/os-release && echo "${VERSION_CODENAME:-unstable}")

# build <package> <upstream version> <GitHub repo> <changelog line>
build() {
  name=$1 version=$2 repo=$3 summary=$4
  src="$WORK/$name-$version"
  echo "==> Downloading $name $version"
  curl -fsSL "https://github.com/$repo/archive/refs/tags/$version.tar.gz" | tar -xz -C "$WORK"
  [ -d "$src" ] || { echo "Expected $src after extracting the $name tarball" >&2; exit 1; }
  cp -R "$REPO_DIR/packaging/$name/debian" "$src/debian"
  cat > "$src/debian/changelog" <<CHANGELOG
$name ($version-$DEB_REVISION) $CODENAME; urgency=medium

  * $summary
    Upstream $version built for Beatnik devices (Raspberry Pi OS $CODENAME).

 -- Beatnik <maintainer@example.com>  $(date -R)
CHANGELOG
  echo "==> Building $name $version-$DEB_REVISION"
  (cd "$src" && dpkg-buildpackage -b -us -uc --no-sign >"$WORK/$name.build.log" 2>&1) || {
    tail -n 60 "$WORK/$name.build.log" >&2
    echo "Build of $name failed, see the log above" >&2
    exit 1
  }
  cp "$WORK/${name}_${version}-${DEB_REVISION}_"*.deb "$OUT_DIR/"
}

build nqptp "$NQPTP_VERSION" mikebrady/nqptp \
  "Timing daemon for Shairport Sync AirPlay 2, installed together with shairport-sync."
build shairport-sync "$SPS_VERSION" mikebrady/shairport-sync \
  "Shairport Sync for Snapserver: AirPlay 2, stdout backend pinned to 44100:16:2."

echo "==> Packages in $OUT_DIR:"
ls -1 "$OUT_DIR"/*.deb
