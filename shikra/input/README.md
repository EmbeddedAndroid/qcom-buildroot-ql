# shikra/input: hand-placed flash input files

The build needs no signed input: the SPL (`xbl.elf`) carries a qtestsign
test signature and the FIT (`uefi.elf`) none.

## Flash dependencies

The `flash-bootimage`, `flash-uki` and `flash-lava-package` targets resolve
each file they need in priority order:

1. `shikra/input/`: manually placed
2. the Yocto deploy directory
   (`yocto/build/tmp/deploy/images/shikra-evk-open-fw/core-image-base-shikra-evk-open-fw.rootfs.qcomflash/`)
3. `shikra/blobs/`: populated by `make fetch-blobs`

The target exits with an error naming the missing file if none of the three
locations has it.

**Fast (minutes):** `make fetch-blobs` downloads the Shikra boot binaries
00106 from the Qualcomm Software Center, installs
[qcom-ptool](https://github.com/qualcomm-linux/qcom-ptool) into a local venv
and generates the GPT tables and rawprogram XMLs of the `shikra-evk` eMMC
layout into `shikra/blobs/`. The build runs it on its own: the SPL and the
FIT need files from the boot binaries.

**Slow (hours):** `make yocto` builds the meta-qcom `shikra-evk-open-fw`
image; its deploy directory carries the same files.
