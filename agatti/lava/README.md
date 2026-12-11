# Flashing a qrb2210-arduino-imola board via LAVA

These job definitions flash a **remote** Arduino UNO Q
(`qrb2210-arduino-imola`) in the LAVA lab (`lava.infra.foundries.io`) instead
of running `qdl` over USB against a board on your desk. The lab boards are not
USB-reachable, so LAVA fetches a flat flash tarball over HTTP onto its worker
and runs `qdl` there (`deploy: to: qdl` + `boot: method: qdl`,
`storage: emmc`).

Two jobs, mirroring the local USB flash paths:

| Job YAML | `make` target | Flashes | rootfs | Runs |
|---|---|---|---|---|
| `flash-lava.yaml` | `make flash-lava` | the edk2 eMMC layout with this build's tz, uefi and efi | initramfs in the UKI | boot to the Buildroot shell |
| generated from `test-plan` | `make flash-lava-test` | the same | UKI rebuilt with the test overlay | the suites of the plan |

`flash-lava` flashes the tarball `make flash-usb` writes over USB: the GPT,
the boot firmware (XBL, RPM, ...) and this build's tz, uefi and efi.

## Quick start

```sh
make flash-lava          # loader + kernel     -> upload, submit, monitor
make flash-lava-test     # loader + kernel + the test plan (qcom/lava/README.md)
for p in optee connectivity media; do
	make flash-lava-test LAVA_TEST_PLAN=$PWD/agatti/lava/test-plan-$p
done
```

The suites are split over four plans, one job each, because every entry
adds a clone of its repository to the initramfs and the 2 GB UNO Q only
boots an initramfs of up to about 150 MiB. The lab has both the 2 GB and
the 4 GB board under the same device type, so every plan has to fit the
small one:

| Plan | Suites | Initramfs |
|---|---|---|
| `test-plan` | boot-handoff, probe failures, remoteproc, ADSP, TQFTP, RMTFS, eMMC, hotplug, thermal, watchdog, RNG | 81 MiB |
| `test-plan-optee` | optee-xtest, CPUFreq, RTC | 70 MiB |
| `test-plan-connectivity` | remoteproc-smoke, Wi-Fi, Bluetooth, Ethernet inventory | 74 MiB |
| `test-plan-media` | v4l2 (Venus), audio card | 69 MiB |

The bound comes from the EFI memory map at ExitBootServices on the 2 GB
board (`efi=debug`): U-Boot keeps 442 MiB for its load addresses
(`board_late_init`), and the UKI image and systemd-stub's copy of the
initramfs take two more blocks the size of the initramfs. KASLR then puts
the 85 MiB kernel at a random slot, and the EFI stub needs one free
region for its own copy of the initramfs. Above the bound the kernel can
land in the only region large enough, and the stub then fails with
`EFI stub: ERROR: Failed to load initrd: 0x8000000000000009`. One plan with
every suite would be about 165 MiB.

The lab has no tag for the memory size in the generated jobs, so
`make flash-lava-test` lands on either board; the plans fit both. To pin
a job to the 2 GB board, add `tags: [2gb]` to the generated YAML before
submitting it.

`make flash-lava` needs `agatti/output/uefi.elf` and a QTI-signed `tz.mbn`
(`agatti/output/` from `make sign-bl2`, or `agatti/input/`), and
`agatti/output/efi.bin`; it fetches the boot binaries and the qcom-ptool
eMMC layout (`make fetch-blobs`) on demand. The tarball rewrites the whole
eMMC layout of the edk2 boot firmware, so the job does not depend on what the
previous job left on the board. To only build the tarball, run
`make flash-lava-package`.

`submit.sh` mints an upload URL through the LAVA MCP (`qcom/lava/mint_lava.py`),
uploads the tarball, then either opens an interactive session on a reserved
board (`qcom/lava/connect.sh`) or submits a one-shot flash job and follows it
(`FLASH_LAVA_CONNECT=0`, the default without a terminal). It needs `jq` and a
LAVA API token, read from `~/.claude.json` or `$LAVA_TOKEN`; see
`kodiak/lava/README.md` for generating a token and for submitting by hand over
the REST API. Override the submitted job with `FLASH_LAVA_JOB=`.

## The `path:` note

`make flash-lava` builds a FLAT tarball (files at the root), so the job
leaves `path:` unset.

## Login

The Buildroot initramfs logs in as `root` without a password at
`buildroot login:`.
