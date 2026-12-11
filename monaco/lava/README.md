# Flashing a VENTUNO Q board via LAVA

These job definitions flash a **remote** Arduino VENTUNO Q
(`monaco-arduino-monza`) in the LAVA lab (`lava.infra.foundries.io`) instead
of running `qdl` over USB against a board on your desk. The lab boards are
not USB-reachable, so LAVA fetches a flat flash tarball over HTTP onto its
worker and runs `qdl` there (`deploy: to: qdl` + `boot: method: qdl`,
`storage: emmc`).

Three jobs, mirroring the local USB flash paths:

| Job YAML | `make` target | Flashes | rootfs | Runs |
|---|---|---|---|---|
| `flash-lava.yaml` | `make flash-lava` | loader + kernel (tz, uefi and efi partitions) | initramfs in the UKI | boot to the Buildroot shell |
| `flash-lava-yocto.yaml` | `make flash-lava-yocto` | complete Yocto release (every rawprogram and patch) | `rootfs.img` | boot to the Yocto login |
| generated from `test-plan` | `make flash-lava-test` | loader + kernel | UKI rebuilt with the test overlay | `monaco/lava/test-plan` (test-definitions and qcom-linux-testkit suites) |

`flash-lava` flashes the tarball `make flash-usb` writes over USB, with the
same qdl arguments plus the lab's --serial and --skipblock;
`flash-lava-yocto` is the LAVA counterpart of `flash-yocto`. The VENTUNO Q
boots from eMMC. This build writes the tz and uefi partitions of both slots
and the efi partition; the partition table, the rest of the boot firmware
and the CDT stay as the board has them. The LAVA qdl method addresses
partitions by sector, so `rawprogram0.xml` carries the sectors of the qcom-ptool
`platforms/qcs8275-monza.yaml` eMMC layout since 0c91def (the one meta-qcom
pins and the lab images write): a board on an older layout must first be
flashed with a complete release (`make flash-lava-yocto`, or
`make flash-yocto` over USB).

## Quick start

```sh
make flash-lava          # loader + kernel     -> upload, submit, monitor
make flash-lava-yocto    # full Yocto release  -> upload, submit, monitor
make flash-lava-test     # loader + kernel + the test plan (qcom/lava/README.md)
```

`test-plan` also runs qcom-linux-testkit suites for the blocks the
test-definitions plan does not cover: Ethernet, PCIe, USB host, Wi-Fi
firmware, Bluetooth, cpufreq, thermal, watchdog and hwrng.

`make flash-lava` needs `monaco/output/uefi.elf` and a QTI-signed `tz.mbn`
(`monaco/output/` from `make sign-bl2`, or `monaco/input/`), and
`monaco/output/efi.bin`, and the firehose programmer (`make fetch-blobs`,
or `monaco/input/` or a Yocto build). To only build the tarball, run
`make flash-lava-package` / `make flash-lava-yocto-package`.

`submit.sh` mints an upload URL through the LAVA MCP (with the `claude` CLI),
uploads the tarball, then either opens an interactive session on a reserved
board (`qcom/lava/connect.sh`) or submits a one-shot flash job and follows it
(`FLASH_LAVA_CONNECT=0`, the default without a terminal). It needs `jq` and a
LAVA API token, read from `~/.claude.json` or `$LAVA_TOKEN`; see
`kodiak/lava/README.md` for generating a token and for submitting by hand over
the REST API. Override the submitted job with `FLASH_LAVA_JOB=` /
`FLASH_LAVA_YOCTO_JOB=`.

## The `path:` note

`make flash-lava` and `make flash-lava-yocto` build FLAT tarballs (files at the
root), so the jobs leave `path:` unset. Yocto's own
`core-image-base-ventuno-q.rootfs.qcomflash.tar.gz` is nested under a
directory: set `path:` (and `rootfs_image:`) to that directory to flash it.

## Login

The Buildroot initramfs logs in as `root` without a password at
`buildroot login:`. The Yocto release logs in as `root` / `oelinux123`.
