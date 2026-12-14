# SnoopDoor

iOS (SwiftUI, iOS 16+) firmware **read / flash** tool for your own EKEN/AIWIT
(Allwinner V837s) doorbell, working over **adb-over-Wi-Fi**. On-device OTA image
tools included. De-cloud is the point.

Built to be compiled unsigned on GitHub Actions and sideloaded (LiveContainer /
AltStore / etc.). **The Swift transport code has not been run against a real
device yet** — it's written to the AOSP adb spec and the firmware RE, and is
meant to be iterated on-device. The firmware *logic* (CRC-32 / TLV) is a direct
port of the proven `mkota.py` and has a built-in self-test (Image tab) that
checks it against reference vectors.

## What works / what's where
- **Connect** — adb over TCP (default 5555). Shows the device banner; button to
  make adb-TCP persistent across reboot.
- **Dump** — lists `/dev/by-name/*` (sizes from `/proc/mtd`), dumps any partition
  to Files via `exec:dd` (raw stdout, no PTY mangling). Back up before flashing.
- **Flash** — pick an image + target partition: **backs up the partition first**,
  pushes via adb sync, `dd`-writes, then **read-back CRC-32 verify**. Boot-chain
  partitions are flagged (FEL recovery needed if they go wrong).
- **Image** — unpack/inspect the TLV OTA format (`type/len/crc32`), with a
  self-test proving the CRC/TLV code matches the device byte-for-byte.
- **Live** — experimental placeholder only (see below).

## Why this works (from the firmware RE)
- OTA/flash integrity is **standard CRC-32 only — no signature** (proven by
  disassembly of `ciapp:check_fw` / `fua_ota_parse_ota_fw`; its CRC table is
  bit-exact zlib). So editing a partition and re-CRCing yields an image the
  device accepts.
- Backing store is MTD; `/dev/by-name/<p>` → `/dev/mtdblockN`.
- `/etc/init.d/adbd` enables TCP when `ADB_TRANSPORT_PORT=5555` is uncommented;
  the root overlay is writable so it persists.

## First-time adb-over-Wi-Fi (one USB session on a PC)
```
adb shell "sed -i 's/^#\(ADB_TRANSPORT_PORT=5555\)/\1/' /etc/init.d/adbd"
adb shell "mount -o remount,rw / ; sync"
adb reboot
```
Then connect to the doorbell's IP in the app. (Assumes `ro.adb.secure=0`, which
these doorbells ship — if not, pre-seed an adb key into `/data/misc/adb/adb_keys`.)

## Build
CI (`.github/workflows/build.yml`): push a `vX.Y.Z` tag → builds an unsigned IPA
and attaches it to the GitHub Release. Locally: `xcodegen generate && open
SnoopDoor.xcodeproj`.

## Safety
- Always Dump a full backup before Flash (the Flash flow also auto-backs-up).
- Keep **Allwinner FEL** USB recovery ready before writing `boot0`/`boot`/`misc`.
- Flashing is to *your own* device.

## Live-view (experimental, not functional)
HZCrypt on the control channel is **AES-128-CBC** (key via an MD5 step). The
cloud config exposes `enable_encryption*` toggles — serving them as `0` (see the
companion PC-side `fake_ota_server.py`) is the intended way to drop P2P to
plaintext and decode `ff73`=HEVC / `ff27`=audio with VideoToolbox, instead of
cracking the key. Fallback is the `cam_divert` HEVC mirror. The decode pipeline
is not built yet.

## Companion tools (not in this app; from the RE work)
`mkota.py` (build/verify OTA images), `fwsplit.py` (carve a raw dump),
`fake_ota_server.py` (cableless OTA via DNS redirect), `unsq.py`, `armdis.py`.
