# pakala/input: pre-built and flash input files

This directory holds files the build does not produce and that must be placed
here manually before use.

## tz.mbn

XBL authenticates the TZ image with the QTI authenticator even with secure
boot disabled, so the TF-A BL2 needs a QTI signature; the SM8750 takes an
ECDSA P-384 QTI signature bound to the SoC hardware version (MBN v7). `make
sign-bl2` (run by `make tfa` when `CASS_CAPABILITY` is set) signs it through
the QTI remote signing service into `pakala/output/tz.mbn`. Without access to
that service, place a QTI-signed `tz.mbn` here: the flash targets use
`pakala/output/tz.mbn` when it exists and this file otherwise. BL2 loads BL31,
OP-TEE and U-Boot from the FIP in the uefi partition; sign a new tz.mbn
whenever the TF-A tree changes.

## Flash dependencies

The `flash-bootimage`, `flash-uki` and `flash-lava-package` targets resolve
each file they need in priority order:

1. `pakala/input/`: manually placed
2. the Yocto deploy directory
   (`yocto/build/tmp/deploy/images/sm8750-mtp/core-image-base-sm8750-mtp.rootfs.qcomflash/`)
3. `pakala/blobs/`: populated by `make fetch-blobs`

The target exits with an error naming the missing file if none of the three
locations has it.

**Fast (minutes):** `make fetch-blobs` downloads the SM8750 boot binaries
00045 from the Qualcomm Software Center, installs
[qcom-ptool](https://github.com/qualcomm-linux/qcom-ptool) into a local venv
and generates the GPT tables and rawprogram XMLs of the `sm8750-mtp` UFS
layout into `pakala/blobs/`.

**Slow (hours):** `make yocto` builds the meta-qcom `sm8750-mtp` image; its
deploy directory carries the same files.
