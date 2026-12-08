# Flashing a qcs615-ride board via LAVA

These job definitions flash a **remote** QCS615 Ride (`qcs615-ride`) in the
LAVA lab (`lava.infra.foundries.io`) instead of running `qdl` over USB against
a board on your desk. The lab boards are not USB-reachable, so LAVA fetches a
flat flash tarball over HTTP onto its worker and runs `qdl` there
(`deploy: to: qdl` + `boot: method: qdl`, `storage: ufs`).

Three jobs, mirroring the local USB flash paths:

| Job YAML | `make` target | Flashes | rootfs | Runs |
|---|---|---|---|---|
| `flash-lava.yaml` | `make flash-lava` | loader + kernel (LUNs 1, 2, 4; efi partition only on LUN 0) | initramfs in the UKI | boot to the Buildroot shell |
| `flash-lava-yocto.yaml` | `make flash-lava-yocto` | complete Yocto release (all LUNs + patches) | `rootfs.img` | boot to the Yocto login |
| generated from `test-plan` | `make flash-lava-test` | loader + kernel | UKI rebuilt with the test overlay | the test-definitions suite |

`flash-lava` = `flash-bootimage` + `flash-uki` combined; `flash-lava-yocto` is
the LAVA counterpart of `flash-yocto`. The QCS615 Ride boots from LUNs 1 and 2
(XBL, both boot LUNs), 4 (the rest of the boot chain, including the tz and uefi
partitions this build writes) and 0 (the ESP); LUN 3 (CDT) is left alone.

## Quick start

```sh
make flash-lava          # loader + kernel     -> upload, submit, monitor
make flash-lava-yocto    # full Yocto release  -> upload, submit, monitor
make flash-lava-test     # loader + kernel + the test plan (qcom/lava/README.md)
```

`make flash-lava` needs `talos/output/uefi.elf` and a QTI-signed `tz.mbn`
(`talos/output/` from `make sign-bl2`, or `talos/input/`), and
`talos/output/efi.bin`; it fetches the boot binaries and partition tables
(`make fetch-blobs`) on demand. To only build the tarball, run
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
`core-image-base-qcs615-ride.rootfs.qcomflash.tar.gz` is nested under a
directory: set `path:` (and `rootfs_image:`) to that directory to flash it.

## Login

The Buildroot initramfs logs in as `root` without a password at
`buildroot login:`. The Yocto release logs in as `root` / `oelinux123`.
