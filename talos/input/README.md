# talos/input: pre-built and flash input files

This directory holds files the build does not produce and that must be placed
here manually before use.

## tz.mbn

XBL authenticates the TZ image with the QTI authenticator even with secure
boot disabled, so the TF-A BL2 needs a QTI signature; the QCS615 takes RSA QTI
signatures only. `make sign-bl2` (run by `make tfa` when `CASS_CAPABILITY` is
set) signs it through the QTI remote signing service into `talos/output/tz.mbn`.
Without access to that service, place a QTI-signed `tz.mbn` here: the flash
targets use `talos/output/tz.mbn` when it exists and this file otherwise. BL2
loads BL31, OP-TEE and U-Boot from the FIP in the uefi partition; sign a new
tz.mbn whenever the TF-A tree changes.

## Flash dependencies

The `flash-bootimage`, `flash-uki` and `flash-lava-package` targets resolve
each file they need in priority order:

1. `talos/input/`: manually placed
2. the Yocto deploy directory
   (`yocto/build/tmp/deploy/images/qcs615-ride/core-image-base-qcs615-ride.rootfs.qcomflash/`)
3. `talos/blobs/`: populated by `make fetch-blobs`

The target exits with an error naming the missing file if none of the three
locations has it.

**Fast (minutes):** `make fetch-blobs` downloads the QCS615 boot binaries
00142 from the Qualcomm Software Center, installs
[qcom-ptool](https://github.com/qualcomm-linux/qcom-ptool) into a local venv
and generates the GPT tables and rawprogram XMLs of the `qcs615-ride` UFS
layout into `talos/blobs/`.

**Slow (hours):** `make yocto` builds the meta-qcom `qcs615-ride` image; its
deploy directory carries the same files.
