<h1 align="center">vb-patch</h1>

<p align="center">
  Disable <b>dm-verity</b> and <b>AVB verification</b> in Android <code>vbmeta</code> images.<br>
  Tiny, dependency-free Python CLI for Termux, Linux and macOS.
</p>

<p align="center">
  <img alt="license" src="https://img.shields.io/badge/license-MIT-blue">
  <img alt="python" src="https://img.shields.io/badge/python-3.8%2B-green">
  <img alt="platform" src="https://img.shields.io/badge/platform-Termux%20%7C%20Linux%20%7C%20macOS-lightgrey">
</p>

---

## Why

Flashing a GSI, a custom ROM or a modified `system`/`vendor` image usually needs verified boot
turned off, otherwise the device bootloops or refuses to boot. `fastboot` can do this with
`--disable-verity --disable-verification`, but sometimes you want a **patched `vbmeta.img` file**
you can keep, inspect or flash later. That is what `vb-patch` makes.

## Install

**Termux / Linux / macOS (one line):**

```bash
curl -fsSL https://raw.githubusercontent.com/xauusd25/vb-patch/main/installer.sh | bash
```

Add `-s -- --with-fastboot` to also install `fastboot`:

```bash
curl -fsSL https://raw.githubusercontent.com/xauusd25/vb-patch/main/installer.sh | bash -s -- --with-fastboot
```

**From a clone:**

```bash
git clone https://github.com/xauusd25/vb-patch.git
cd vb-patch
bash installer.sh          # or: pip install .
```

**No install at all:**

```bash
python3 -m vb_patch vbmeta.img
```

The installer puts the commands `vb-patch` and `vbp` in `~/.local/bin` (`$PREFIX/bin` on Termux).
Re-run it any time to update. Remove with `bash installer.sh --uninstall`.

## Usage

```bash
vb-patch vbmeta.img                  # patch -> vbmeta_patched.img  (shorthand for `patch`)
vb-patch patch vbmeta.img -o out.img # choose the output file
vb-patch patch -i vbmeta.img         # patch in place (keeps vbmeta.img.bak)
vb-patch patch -m verity vbmeta.img  # only disable verity
vb-patch patch -f vbmeta.img         # patch, then `fastboot flash vbmeta`
vb-patch patch -f -p vbmeta_system vbmeta_system.img
vb-patch info vbmeta.img             # show header and current flags
vb-patch restore vbmeta_patched.img  # clear the flags again
```

| Option | Meaning |
| --- | --- |
| `-o, --output FILE` | Write the result to `FILE` (default `<name>_patched.img`) |
| `-i, --in-place` | Overwrite the input, keeping a `.bak` copy |
| `-m, --mode` | `both` (default), `verity` or `verification` |
| `-f, --flash` | Flash the result with `fastboot` afterwards |
| `-p, --partition` | Partition to flash (default `vbmeta`) |
| `-y, --yes` | Skip the confirmation prompt before flashing |

Example output:

```text
vbmeta.img (before)
  size            : 4096 bytes
  libavb version  : 1.0
  algorithm       : SHA256_RSA4096
  flags           : 0x00000000  [none (verity & verification ON)]

vbmeta_patched.img (after)
  flags           : 0x00000003  [HASHTREE_DISABLED, VERIFICATION_DISABLED]

[+] patched image written: vbmeta_patched.img
```

### Typical GSI flow

```bash
# 1. get vbmeta.img from your stock firmware (fastboot ROM / payload)
# 2. patch it
vb-patch vbmeta.img
# 3. reboot to bootloader and flash
fastboot flash vbmeta vbmeta_patched.img
# also patch/flash vbmeta_system / vbmeta_vendor if your device has them
```

## How it works

Every vbmeta image starts with a 256-byte big-endian AVB header. At offset **120** there is a
32-bit `flags` field:

| Bit | Name | Effect |
| --- | --- | --- |
| `0x1` | `HASHTREE_DISABLED` | turns dm-verity off |
| `0x2` | `VERIFICATION_DISABLED` | turns verification off |

`vb-patch` sets those bits and changes nothing else (one byte, in practice). It does **not**
re-sign the image, so the bootloader must be **unlocked**. `restore` clears the bits and gives
back the original, correctly signed image.

## Notes and caveats

- **Unlocked bootloader required.** A patched, unsigned vbmeta will not boot on a locked device.
- Only images that start with the `AVB0` magic are accepted. `boot`, `vendor_boot` and similar
  images carry a vbmeta *footer*; the bootloader reads flags from the `vbmeta` partition, so
  patch that instead.
- Devices with `vbmeta_system` / `vbmeta_vendor` may need those patched too.
- Changing verity state can require a **data wipe** if the device is encrypted.
- Always keep a copy of your stock `vbmeta.img`. Flashing is done at your own risk.

## Development

```bash
python3 -m unittest discover -s tests -v
```

```text
vb_patch/
  core.py      header parsing + flag patching (no I/O)
  cli.py       argparse CLI, fastboot flashing
tests/         unittest suite
installer.sh   universal installer (Termux / Linux / macOS)
```

## License

[MIT](LICENSE) © 2026 xauusd25
