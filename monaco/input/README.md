# monaco/input: pre-built and flash input files

This directory holds files the build does not produce and that must be placed
here manually before use.

## tz.mbn

XBL authenticates the TZ image with the QTI authenticator even with secure
boot disabled, so the TF-A BL2 needs a QTI signature, and on Monaco a SW
image version (SWIV) segment. `make sign-bl2` (run by `make tfa` when
`CASS_CAPABILITY` is set) adds the segment and signs the image through the
QTI remote signing service into `monaco/output/tz.mbn`. Without access to
that service, place a QTI-signed `tz.mbn` here: the flash targets use
`monaco/output/tz.mbn` when it exists and this file otherwise. BL2 loads
BL31, OP-TEE and U-Boot from the FIP in the uefi partition; sign a new
tz.mbn whenever the TF-A tree changes.

## prog_firehose_ddr.elf

The `flash-bootimage`, `flash-uki` and `flash-lava-package` targets need the
eMMC firehose programmer qdl loads in EDL mode, and resolve it in priority
order:

1. `monaco/input/`: manually placed
2. the Yocto deploy directory
   (`yocto/build/tmp/deploy/images/ventuno-q/core-image-base-ventuno-q.rootfs.qcomflash/`)
3. `monaco/blobs/`: populated by `make fetch-blobs`

The target exits with an error naming the file if none of the three
locations has it.

**Fast (minutes):** `make fetch-blobs` downloads the public QCS8300 boot
binaries from the Qualcomm Software Center and keeps their firehose
programmer, the one the board's Yocto image ships. No Qualcomm account
needed.

**Full (hours):** `make yocto` builds the complete VENTUNO Q image
(meta-qcom-arduino), which also gives `make flash-yocto` and
`make flash-lava-yocto` a full release to flash.
