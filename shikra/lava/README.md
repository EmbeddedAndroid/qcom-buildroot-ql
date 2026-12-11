# Flashing a shikra-iqs-evk board via LAVA

These job definitions flash a **remote** Shikra IQS EVK (`shikra-iqs-evk`) in the
LAVA lab (`lava.infra.foundries.io`) instead of running `qdl` over USB against
a board on your desk. The lab boards are not USB-reachable, so LAVA fetches a
flat flash tarball over HTTP onto its worker and runs `qdl` there
(`deploy: to: qdl` + `boot: method: qdl`, `storage: emmc`).

Three jobs, mirroring the local USB flash paths:

| Job YAML | `make` target | Flashes | rootfs | Runs |
|---|---|---|---|---|
| `flash-lava.yaml` | `make flash-lava` | loader + kernel (boot firmware, xbl, uefi and efi partitions) | initramfs in the UKI | boot to the Buildroot shell |
| `flash-lava-yocto.yaml` | `make flash-lava-yocto` | complete Yocto release (rawprogram0 + patch0) | `rootfs.img` | boot to the Yocto login |
| generated from `test-plan` | `make flash-lava-test` | loader + kernel | UKI rebuilt with the test overlay | the test-definitions suite |

`flash-lava` = `flash-bootimage` + `flash-uki` combined; `flash-lava-yocto` is
the LAVA counterpart of `flash-yocto`. The Shikra IQS EVK boots from eMMC.
Both jobs write the user area only (`rawprogram0.xml`): `rawprogram0-boot.xml`
the partition tables of the qcom-ptool shikra-evk eMMC layout (the one
meta-qcom flashes; a board with another layout gets its partitions moved to
this one), the xbl and uefi partitions of this build and the stock firmware of
the other boot partitions, `rawprogram0-only-kernel.xml` the ESP.
The ddr partition and the cdt partition (eMMC boot partition 1,
`rawprogram1.xml`) are left alone.

## Quick start

```sh
make flash-lava          # loader + kernel     -> upload, submit, monitor
make flash-lava-yocto    # full Yocto release  -> upload, submit, monitor
make flash-lava-test     # loader + kernel + the test plan (qcom/lava/README.md)
```

`make flash-lava` needs `shikra/output/xbl.elf`, `shikra/output/uefi.elf`
(`make bootimage`) and `shikra/output/efi.bin` (`make uki`); it fetches the boot binaries and partition tables
(`make fetch-blobs`) on demand. To only build the tarball, run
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
`core-image-base-shikra-evk-open-fw.rootfs.qcomflash.tar.gz` is nested under a
directory: set `path:` (and `rootfs_image:`) to that directory to flash it.

## Login

The Buildroot initramfs logs in as `root` without a password at
`buildroot login:`. The Yocto release logs in as `root` / `oelinux123`.
