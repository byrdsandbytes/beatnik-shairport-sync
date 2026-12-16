# Beatnik Shairport Sync packages

Debian packages of [Shairport Sync](https://github.com/mikebrady/shairport-sync) (AirPlay 1 and 2) and its timing daemon [NQPTP](https://github.com/mikebrady/nqptp) for Beatnik devices: 64-bit Raspberry Pi OS Bookworm (`arm64`). Upstream publishes no binaries, and Debian Bookworm only has Shairport Sync 3.3.8 without AirPlay 2, so this repository builds them. The sources are not changed; only the Debian packaging in [`packaging/`](packaging) is added.

The [Beatnik Hardware API](https://github.com/byrdsandbytes/beatnik-hardware-api) installs the packages of the latest release with `POST /api/update/shairport-sync`. Why things are done this way: [docs/CONCEPT.md](docs/CONCEPT.md).

## What the packages do

| Package | Content |
|---|---|
| `shairport-sync` | Shairport Sync built with the ALSA, `stdout`, pipe and dummy backends, soxr, Avahi, OpenSSL, metadata pipe, AirPlay 2 and FFmpeg. Replaces the distribution's package of the same name. Ships `/etc/shairport-sync.conf` with the `stdout` backend pinned to 44100 / S16_LE / 2 channels, the format Snapserver reads. The standalone `shairport-sync.service` is installed but **not enabled**: on Beatnik devices Snapserver starts its own Shairport Sync instances |
| `nqptp` | NQPTP, needed for AirPlay 2, enabled and started on install. Its shared memory interface version must match Shairport Sync's (`smi11` for 5.8.2 and 1.2.9), so both always come from the same release |

Versions: upstream versions are pinned in [`SHAIRPORT_SYNC_VERSION`](SHAIRPORT_SYNC_VERSION) and [`NQPTP_VERSION`](NQPTP_VERSION). Package versions are `<upstream>-0+beatnik<n>`, for example `5.8.2-0+beatnik1`.

## Install on a device

```bash
BASE=https://github.com/byrdsandbytes/beatnik-shairport-sync/releases/latest/download
wget ${BASE}/shairport-sync_5.8.2-0+beatnik1_arm64.deb ${BASE}/nqptp_1.2.9-0+beatnik1_arm64.deb   # names: see the release
sudo apt-get update
sudo apt-get install --no-install-recommends -o Dpkg::Options::="--force-confnew" ./nqptp_*.deb ./shairport-sync_*.deb
sudo systemctl disable --now shairport-sync   # Snapserver starts its own instances
sudo systemctl restart snapserver             # so its instances use the new binary
```

`--force-confnew` takes the packaged `/etc/shairport-sync.conf`; a previous file is kept as `/etc/shairport-sync.conf.dpkg-old`. If `/usr/local/bin/shairport-sync` exists (a build from source), remove it: it comes first in `PATH`.

Verify:
```bash
shairport-sync -V            # 5.8.2-AirPlay2-smi11-...-stdout-...
systemctl is-active nqptp    # active
journalctl -u snapserver -n 50
```

Back to the distribution's package:
```bash
sudo apt-get install --allow-downgrades shairport-sync/bookworm
sudo apt-get remove nqptp
sudo mv /etc/shairport-sync.conf.dpkg-old /etc/shairport-sync.conf
sudo systemctl restart snapserver
```

## Build

The packages are built for the Debian release and architecture the script runs on, so build in a Bookworm container on an arm64 machine (Apple Silicon Mac, arm64 CI runner). Takes a few minutes; the result goes to `out/`:

```bash
docker run --rm -v "$PWD":/src -w /src debian:bookworm scripts/build-debs.sh
```

`DEB_REVISION` (default `0+beatnik1`) sets the Debian revision. Test an install in a clean container:

```bash
docker run --rm -it -v "$PWD/out":/debs:ro debian:bookworm bash -c \
  'apt-get update -qq && apt-get install -y --no-install-recommends /debs/*.deb && shairport-sync -V && shairport-sync -X -o dummy'
```

## Release

1. Bump [`SHAIRPORT_SYNC_VERSION`](SHAIRPORT_SYNC_VERSION) and, if upstream released one, [`NQPTP_VERSION`](NQPTP_VERSION). Check [`CONFIGURATIONFILECHANGES5.md`](https://github.com/mikebrady/shairport-sync/blob/master/CONFIGURATIONFILECHANGES5.md) and the release notes for changes to the `stdout` backend or the command line options Snapserver uses (`--output`, `--metadata-pipename`, `--get-coverart`, `--port`, `--name`).
2. Open a pull request: the [workflow](.github/workflows/build.yml) builds the packages on an arm64 runner, which shows whether Bookworm's libraries still suffice.
3. Tag `v<shairport-sync version>-<n>`, for example `v5.8.2-1` (next packaging change of the same version: `v5.8.2-2`). The workflow checks that the tag matches the pinned version, builds `shairport-sync_<version>-0+beatnik<n>_arm64.deb` and `nqptp_<version>-0+beatnik<n>_arm64.deb`, and publishes the release. Devices pick it up through the Hardware API.
