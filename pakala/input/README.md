# pakala/input: files the build does not produce

| File | Needed by | Description |
|------|-----------|-------------|
| `tz.mbn` | `flash-loader`, `flash-lava-package` | Optional. A QTI-signed TF-A BL2 for users without access to the QTI remote signing service. The flash targets use `pakala/output/tz.mbn` (from `make tz-qti-sign`) when it exists and this file otherwise. |

The tz partition image must carry a QTI signature: XBL authenticates the
TZ image with the QTI authenticator even with secure boot disabled. The
SM8750 takes MBN v7 ECDSA P-384 QTI signatures bound to the SoC hardware
version. BL2 loads BL31, OP-TEE and U-Boot from the FIP in the uefi
partition; sign a new tz.mbn whenever the TF-A tree changes.

The SM8750 boot binaries (firehose programmer and the boot chain
`flash-lava-package` writes) are downloaded by `make
fetch-bootbinaries`; set `BOOTBINARIES=<dir>` to use an unpacked copy
instead.
