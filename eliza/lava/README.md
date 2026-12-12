# Flashing an eliza-evk-emmc board via LAVA

These job definitions flash a **remote** Eliza CQS EVK (`eliza-evk-emmc`) in the
LAVA lab (`lava.infra.foundries.io`) instead of running `qdl` over USB against
a board on your desk. The lab boards are not USB-reachable, so LAVA fetches a
flat flash tarball over HTTP onto its worker and runs `qdl` there
(`deploy: to: qdl` + `boot: method: qdl`, `storage: emmc`).

Three jobs, mirroring the local USB flash paths:

| Job YAML | `make` target | Flashes | rootfs | Runs |
|---|---|---|---|---|
| `flash-lava.yaml` | `make flash-lava` | loader + kernel (GPT and boot chain; efi partition) | initramfs in the UKI | boot to the Buildroot shell |
| `flash-lava-yocto.yaml` | `make flash-lava-yocto` | complete Yocto release (every partition + patches) | `rootfs.img` | boot to the Yocto login |
| generated from `test-plan` | `make flash-lava-test` | loader + kernel | UKI rebuilt with the test overlay | the test-definitions suite |

`flash-lava` = `flash-bootimage` + `flash-uki` combined; `flash-lava-yocto` is
the LAVA counterpart of `flash-yocto`. The CQS EVK boots from eMMC: the boot
chain of both slots, including the tz and uefi partitions this build writes,
and the ESP are in the user data area. `flash-lava` leaves boot partition 1
(CDT) alone; `flash-lava-yocto` writes the CDT of the release there.

## Quick start

```sh
make flash-lava          # loader + kernel     -> upload, submit, monitor
make flash-lava-yocto    # full Yocto release  -> upload, submit, monitor
make flash-lava-test     # loader + kernel + the test plan (qcom/lava/README.md)
```

`make flash-lava` needs `eliza/output/uefi.elf` and a QTI-signed `tz.mbn`
(`eliza/output/` from `make sign-bl2`, or `eliza/input/`), and
`eliza/output/efi.bin`; it fetches the boot binaries and partition tables
(`make fetch-blobs`) unless `eliza/input/` or the Yocto flash directory has
them all. To only build the tarball, run
`make flash-lava-package` / `make flash-lava-yocto-package`.

`submit.sh` mints an upload URL through the LAVA MCP (`qcom/lava/mint_lava.py`),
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
`core-image-base-eliza-evk-emmc.rootfs.qcomflash.tar.gz` is nested under a
directory: set `path:` (and `rootfs_image:`) to that directory to flash it.

## Login

The Buildroot initramfs logs in as `root` without a password at
`buildroot login:`. The Yocto release logs in as `root` / `oelinux123`.
