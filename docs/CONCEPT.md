# Shairport Sync 5 on Beatnik devices: Concept

Status: implemented, not yet released · Target: Shairport Sync 5.8.2 with NQPTP 1.2.9 (latest releases, 10 December 2026) · Devices: 64-bit Raspberry Pi OS Bookworm (`arm64`)

## Goal

Make Shairport Sync (AirPlay) updatable on Beatnik devices through the Hardware API (`POST /api/update/shairport-sync`), like the API, bleno and the controller, and move the devices to Shairport Sync 5, without breaking the way Snapserver uses it.

## Current state

- **Install:** the OS image installs the `shairport-sync` package of the distribution ([snapcast-pi `install.sh`](https://github.com/byrdsandbytes/snapcast-pi): `apt install shairport-sync`) and disables its service. Raspberry Pi OS Bookworm takes it from Debian: version **3.3.8**, classic AirPlay only. Debian Trixie has 4.3.7 and only Debian unstable has 5.x (5.6.3). The Raspberry Pi archive doesn't carry it. If a device reports a 4.x version, the image built it from source into `/usr/local/bin`; check with `which -a shairport-sync`.
- **No upstream binaries:** [mikebrady/shairport-sync](https://github.com/mikebrady/shairport-sync) publishes source tags only, no release assets, and no Debian packages. The official way is building on the device (about 7 minutes on a Pi, plus 500 MB of build tools).
- **How Snapserver uses it:** `snapserver.conf` has two `airplay://` sources, one on port 5000 ("AirPlay1") and one on port 7000 ("AirPlay2"). For each, Snapserver starts `shairport-sync "--name=<devicename>" --output=stdout --get-coverart "--metadata-pipename=/tmp/shairmeta.<pid>.<port>" --port=<port>` and reads raw PCM from its stdout. The sample format is fixed to **44100:16:2** in Snapcast ([`stream_manager.cpp`](https://github.com/badaix/snapcast/blob/develop/server/streamreader/stream_manager.cpp)); it can't be configured for AirPlay sources.
- **AirPlay 2** needs the companion daemon NQPTP running as a system service. Bookworm has no `nqptp` package, so a device with Debian's 3.3.8 serves classic AirPlay on both ports.
- **Hardware API:** `GET /api/update/versions` reports the version with `updatable: false`. The controller shows it and offers the update button for `updatable` targets.

## What changes between 3.x/4.x and 5.x

Checked against the 5.8.2 sources, [`CONFIGURATIONFILECHANGES5.md`](https://github.com/mikebrady/shairport-sync/blob/master/CONFIGURATIONFILECHANGES5.md) and [`BUILD.md`](https://github.com/mikebrady/shairport-sync/blob/master/BUILD.md).

| Change | What it means for Beatnik |
|---|---|
| The `stdout` backend defaults to **48000 frames per second and S32_LE** in AirPlay 2 builds (44100/S16_LE in classic builds), and with `"auto"` or several values it **switches the format to match the input** without telling the reader | Snapserver reads 44100:16:2 and would play noise or the wrong pitch. The config must pin `output_rate = 44100`, `output_format = "S16_LE"`, `output_channels = 2`. Shairport Sync then transcodes 48k lossless and multi-channel input itself (FFmpeg) |
| `--output=stdout`, `--metadata-pipename`, `--get-coverart`, `--port`, `--name` | Unchanged, Snapserver's command line keeps working. Needs a build with `--with-stdout`, `--with-metadata` and `--with-metadata-pipe` |
| NQPTP is required for AirPlay 2, and both talk over a shared memory interface whose version must match (`smi11` for 5.8.2 and 1.2.9) | Ship and install both together, from one release. The Debian packaging encodes this as `Breaks` as well |
| FFmpeg is required by `--with-airplay-2` (AAC and ALAC decoding, resampling, mixdown); Bookworm's FFmpeg 5.1 (`libavutil` 57) is the minimum the sources check for | Bookworm's libraries work; the package pulls `libavcodec59`, `libavutil57`, `libswresample4` in from the Debian repositories (about 30 MB) |
| The startup script now runs as user `shairport-sync` and upstream asks to remove old service files on upgrade | Not relevant for Snapserver, which starts the instances itself as its own user. The standalone service must stay disabled; the package doesn't enable it |
| Config renames (`convolution` → `convolution_enabled`, `pa`/`pw` sections, `session_timeout` 120 → 60 s) | Not used on Beatnik. The shipped config only contains the `stdout` section |
| Several AirPlay 2 instances on one host share one NQPTP clock; when one leaves a group, the others stop (sample config, `nqptp_shared_memory_interface_name`) | Both Snapserver sources would be AirPlay 2 now. Set `params=--service-type%20classic` on the port 5000 source, or drop it (see open questions). This is the same with a 4.x AirPlay 2 build and isn't made worse by the update |

## Principles

1. **One release pins one tested version pair** (`SHAIRPORT_SYNC_VERSION`, `NQPTP_VERSION`). Devices install the latest release of this repository, the way they install the latest beatnik-bleno; they never follow upstream "latest".
2. **Binary and config change together.** The package ships `/etc/shairport-sync.conf` with the pinned stdout format, and the update makes sure that file wins.
3. **Standard packages.** The Debian package has the same name as the distribution's, so apt upgrades it in place, tracks the shared library dependencies, and a downgrade to the distribution's package is one apt command.
4. **Nothing is built on the device.** Building happens in CI on an arm64 runner inside a Bookworm container, so the result links against the libraries the devices have.
5. **Packaging lives here, not in the Hardware API.** The API has no dependency on the Shairport Sync version; the only coupling is Snapserver's sample format. A Shairport Sync release must not need an API release, and vice versa.

## Design

### 1. This repository: packages and releases

[`.github/workflows/build.yml`](../.github/workflows/build.yml) runs on `ubuntu-24.04-arm` (free for public repositories, already used by beatnik-bleno) and runs [`scripts/build-debs.sh`](../scripts/build-debs.sh) inside `debian:bookworm`. The script downloads the pinned upstream tags, adds the packaging from [`packaging/`](../packaging) and builds with `dpkg-buildpackage`. Every push and pull request builds, so a broken build is seen before a release. A tag `v<shairport-sync version>-<n>` publishes a release with `shairport-sync_<version>-0+beatnik<n>_arm64.deb` and `nqptp_<version>-0+beatnik<n>_arm64.deb`; the workflow refuses a tag that doesn't match the pinned version.

Package versions are `<upstream>-0+beatnik<n>`: higher than any Debian release of the same upstream version except a real Debian revision, so a future official Bookworm backport would not be replaced by ours and ours would not be replaced by Trixie's 4.3.7 on a dist-upgrade.

**shairport-sync** ([`packaging/shairport-sync/debian`](../packaging/shairport-sync/debian)):
- Built with ALSA, stdout, pipe and dummy backends, soxr, Avahi, OpenSSL, metadata with pipe, AirPlay 2 and FFmpeg. No D-Bus, MPRIS, MQTT, PulseAudio, PipeWire or convolution: nothing on the device uses them, and each would add libraries. The version string is `5.8.2-AirPlay2-smi11-OpenSSL-Avahi-ALSA-dummy-stdout-pipe-soxr-metadata-sysconfdir:/etc`.
- Ships `/etc/shairport-sync.conf` ([`beatnik-shairport-sync.conf`](../packaging/shairport-sync/debian/beatnik-shairport-sync.conf)) as a conffile with the `stdout` section pinned to 44100 / S16_LE / 2, and the upstream sample config in `/usr/share/doc/shairport-sync/`.
- Installs `shairport-sync.service` and the `shairport-sync` system user (sysusers, through the `installsysusers` debhelper addon, which compat 13 doesn't run by default), but with `dh_installsystemd --no-enable --no-start`: Snapserver starts its own instances.
- `Depends` are generated from the linked libraries, plus `avahi-daemon`; `Recommends: nqptp`; `Breaks: nqptp (<< 1.2.9~)`.

**nqptp** ([`packaging/nqptp/debian`](../packaging/nqptp/debian)): the daemon, its man page and `nqptp.service` (dynamic user, `CAP_NET_BIND_SERVICE` for ports 319 and 320), enabled and started on install. `Conflicts: linuxptp` as in Debian, since both need those ports.

Alternatives considered:
- **Bundle the binary in the API package like CamillaDSP.** Rejected: Shairport Sync is a system daemon with about twenty shared library dependencies and a companion daemon, and `/usr/bin/shairport-sync` belongs to the distribution's package. A second copy in `/opt` would need changes to `snapserver.conf` and still leave the old one installed.
- **Build on the device** from the API (`apt install` of the build tools, `git clone`, `make`). Rejected: 7 minutes and 500 MB per device, needs the full internet at update time, and a failed build leaves a device without AirPlay.
- **Backport Debian's own packaging** of 5.6.3. It needs `debhelper-compat 14`, which Bookworm doesn't have (13.11), and builds in D-Bus, MPRIS, MQTT, PulseAudio and PipeWire. The Beatnik packaging follows its structure (service file, sysusers, `Breaks`) with a reduced feature set and `debhelper-compat 13`.
- **Fork the upstream repositories** and add `debian/` there. Rejected: the sources aren't changed, two forks would still have to be released together, and upstream tags would have to be merged into a branch upstream never has. This repository only holds the packaging and fetches the upstream tarballs.
- **Build in the Hardware API's release workflow and attach the packages to the API release** (the first implementation). Rejected: a Shairport Sync bump would need an API release, every API release would spend an arm64 job on C packaging, and the API has no dependency on the Shairport Sync version.

### 2. Hardware API: `shairport-sync` update target

In the API's `src/services/update.service.ts`, `shairport-sync` is an update target like `bleno`, with `repo: byrdsandbytes/beatnik-shairport-sync` and the packages `shairport-sync` and `nqptp`. The version is read from the asset name (`<package>_<version>_<arch>.deb`), not from the release tag.

`POST /api/update/shairport-sync`:
1. Looks up the latest release here and finds the `shairport-sync` and `nqptp` assets for the device's architecture.
2. Compares with `dpkg-query`, using `dpkg --compare-versions`: if both installed versions are the same or newer, it reports "already up to date" and stops. A source build in `/usr/local/bin` is detected through `shairport-sync -V` for the version report only.
3. Downloads both and runs `apt-get update` (the new libraries come from the Debian repositories; a failure here is reported but not fatal), then `apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confnew` with both files. `confnew` makes the packaged `/etc/shairport-sync.conf` replace the distribution's or a hand-edited one; dpkg keeps the previous file as `/etc/shairport-sync.conf.dpkg-old`. `--no-install-recommends` keeps the graphics drivers that `libavcodec59` recommends (VDPAU, VA-API) off the device.
4. `systemctl disable --now shairport-sync.service` (a standalone instance would take port 7000 and the mDNS name away from Snapserver's), `systemctl enable --now nqptp.service`.
5. Restarts Snapserver if it is active, because the instances it started keep running the old binary until then. AirPlay drops for a few seconds; on a device without Snapserver running nothing is restarted.
6. Warns in the status message if `/usr/local/bin/shairport-sync` exists, since it comes first in `PATH`.

`all` runs `bleno`, `controller`, `shairport-sync`, `api`, the API still last. `GET /api/update/versions` reports `shairport-sync` with `updatable: true` and `nqptp` as a component (`updatable: false`, it comes with `shairport-sync`). The version strings are Debian versions (`5.8.2-0+beatnik1`).

### 3. Controller

Add the `shairport-sync` target to the update view; it behaves like `bleno` (no API restart, poll `/status`). Show the `nqptp` component as "installed with Shairport Sync". The API's `examples/update.service.ts` and `examples/system.service.ts` carry the types.

### 4. OS image

Install the two packages from the latest release here instead of `apt install shairport-sync`, and stop building from source if the image does that. The `systemctl disable shairport-sync` step can stay.

## Rollout

1. **First release here** (`v5.8.2-1`).
2. **API release** with the `shairport-sync` target. Devices get the target with the API update.
3. **Devices:** update Shairport Sync from the controller, or `POST /api/update/shairport-sync`. Manual steps: [README](../README.md#install-on-a-device).
4. **snapserver.conf** (image and existing devices): decide about the two instances (open question 2).
5. **OS image:** install the packages from the release.

## Rollback

```bash
sudo apt-get install --allow-downgrades shairport-sync/bookworm   # Debian's 3.3.8
sudo apt-get remove nqptp
sudo mv /etc/shairport-sync.conf.dpkg-old /etc/shairport-sync.conf
sudo systemctl restart snapserver
```

The version check in the API uses "same or newer", so a device rolled back to 3.3.8 offers the update again; one with a newer package than the release does not.

## Testing

- **CI:** the package build runs on every push and pull request, and on every tag.
- **Local:** `docker run --rm -v "$PWD":/src -w /src debian:bookworm scripts/build-debs.sh` on an Apple Silicon Mac builds the same arm64 packages in a few minutes (`out/`). Installing them in a second `debian:bookworm` container was checked: `shairport-sync -V` shows AirPlay 2, `smi11` and the `stdout` backend, `shairport-sync -X -o dummy` shows the parsed `stdout` section, the `shairport-sync` user is created and in `audio`, and `dpkg -s shairport-sync` lists the conffile and the Bookworm library dependencies.
- **On a device:** update from Debian's 3.3.8 with the route, then: AirPlay from an iPhone to both sources (pitch and sync are right, so the 44100:16:2 pin works), AirPlay 2 grouping with another AirPlay 2 speaker (`nqptp` active), `journalctl -u snapserver` without `shairport sync compiled without stdout audio backend` or format errors, a reboot, and a second run of the route reporting "already up to date". Then the rollback above.

## Decisions

- **Same package name as Debian** (`shairport-sync`), Beatnik revision `-0+beatnik<n>`.
- **Own repository for the packaging**, releases independent of the API, devices follow the latest release (like beatnik-bleno).
- **5.8.2 with NQPTP 1.2.9**, the current releases. Bumping is a pin change plus a tag; the CI build on the pull request shows whether the Bookworm libraries still suffice.
- **Bookworm only.** The script builds for the Debian release it runs in, so a Trixie build is a container image change, but the released packages are built for Bookworm.

## Open questions

1. **What is on the devices today:** Debian's 3.3.8 or a source-built 4.x in `/usr/local/bin`? `GET /api/update/versions` on a device answers it. A source build must be removed, otherwise Snapserver's `airplay:///shairport-sync` source keeps finding it first; the route only warns.
2. **Two AirPlay instances in `snapserver.conf`.** With an AirPlay 2 build both are AirPlay 2 receivers sharing one NQPTP clock. Either give the port 5000 source `params=--service-type%20classic` so it stays a classic receiver, or keep only the port 7000 source (AirPlay 2 receivers accept classic senders too). This belongs to the image and snapcast-pi, not to this repository or the API.
3. **Trixie images.** When devices move to Raspberry Pi OS Trixie, the build container and possibly a second set of packages (`_arm64` for each release, or a suite in the asset name) are needed. The API picks assets by architecture only.
