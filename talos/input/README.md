# talos/input: files the build does not produce

| File | Needed by | Description |
|------|-----------|-------------|
| `tz.mbn` | `flash-loader`, `flash-lava-package` | Optional. A QTI-signed TF-A BL2 for users without access to the QTI remote signing service. The flash targets use `talos/output/tz.mbn` (from `make tz-qti-sign`) when it exists and this file otherwise. |

The tz partition image must carry a QTI signature: XBL authenticates the
TZ image with the QTI authenticator even with secure boot disabled.
QCS615 takes RSA QTI signatures only. BL2 loads BL31, OP-TEE and U-Boot
from the FIP in the uefi partition; sign a new tz.mbn whenever the TF-A
tree changes.

The QCS615 boot binaries (firehose programmer and the boot chain
`flash-lava-package` writes) are downloaded by `make
fetch-bootbinaries`; set `BOOTBINARIES=<dir>` to use an unpacked copy
instead.
