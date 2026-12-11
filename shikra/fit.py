#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause
"""Write the ITS of the Shikra SPL FIT (uefi.elf).

The U-Boot SPL picks a configuration by its description: "pre-ddr" before
DDR training (PMIC, DDR and ECC settings, SHRM, QcLib), "post-ddr" after it
(BL31, OP-TEE, U-Boot, RPM and the OP-TEE partition manifest). SHRM, QcLib
and RPM come split per ELF segment in the boot binaries' fit-elf/, whose
manifest.json gives each segment's file, load and entry address, arch and os.
The layout follows qcom-shikra-spl-fit.inc of meta-qcom master.
"""
import argparse
import json
import os
import sys

BL31_ADDR = 0xa1300000
TOS_FW_CONFIG_ADDR = 0xa1400000
# OP-TEE's CFG_TZDRAM_START.
TEE_ADDR = 0xa1600000
UBOOT_ADDR = 0x9f400000

# (node, description, file in the boot binaries, load address, os)
BLOBS = [
    ("pmic_cocos", "PMIC Cocos Config", "Pmic_Cocos.bin", 0x0c294800, "elf"),
    ("pmic_wailua", "PMIC Wailua Config", "Pmic_Wailua.bin", 0x0c2a0400, None),
    ("dcb_lp4", "DDR Config Block (LP4)", "900B_7_0100_1_dcb.bin", 0x0c2a6400,
     None),
    ("dcb_lp5", "DDR Config Block (LP5)", "900B_7_0100_0_dcb.bin", 0x0c2abc00,
     None),
    ("ecc", "ECC Config", "Shikra_LCP.bin", 0x0c2b1400, None),
]
SEGMENTS = {
    "shrm_1": "SHRM segment 1",
    "shrm_2": "SHRM segment 2",
    "qclib_1": "QcLib segment 1",
    "qclib_2": "QcLib segment 2",
    "rpm_1": "RPM segment 1",
    "rpm_2": "RPM segment 2",
}
PRE_DDR = ["pmic_cocos", "pmic_wailua", "dcb_lp4", "dcb_lp5", "ecc",
           "shrm_1", "shrm_2", "qclib_1", "qclib_2"]
POST_DDR = ["atf", "uboot", "tee", "rpm_1", "rpm_2", "tos_fdt"]


def node(name, desc, path, typ, load=None, entry=None, os_=None,
         arch="arm64"):
    if not os.path.isfile(path):
        sys.exit("fit.py: %s: no such file" % path)
    lines = ["\t\t%s {" % name,
             '\t\t\tdescription = "%s";' % desc,
             '\t\t\tdata = /incbin/("%s");' % path,
             '\t\t\ttype = "%s";' % typ,
             '\t\t\tarch = "%s";' % arch]
    if os_:
        lines.append('\t\t\tos = "%s";' % os_)
    if load is not None:
        lines.append("\t\t\tload = <0x%08x>;" % load)
    if entry is not None:
        lines.append("\t\t\tentry = <0x%08x>;" % entry)
    lines += ['\t\t\tcompression = "none";', "\t\t};"]
    return lines


def addr(value):
    return value if isinstance(value, int) else int(value, 0)


def conf(name, desc, loadables, fdt=None):
    lines = ["\t\t%s {" % name,
             '\t\t\tdescription = "%s";' % desc,
             "\t\t\tloadables = %s;" % ", ".join('"%s"' % n for n in loadables)]
    if fdt:
        lines.append('\t\t\tfdt = "%s";' % fdt)
    return lines + ["\t\t};"]


def main():
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("-o", "--output", required=True)
    p.add_argument("--blobs", required=True, help="fetch-blobs directory")
    p.add_argument("--bl31", required=True)
    p.add_argument("--tee", required=True)
    p.add_argument("--tos-fw-config", required=True)
    p.add_argument("--u-boot", required=True, help="u-boot-nodtb.bin")
    p.add_argument("--u-boot-dtb", required=True)
    a = p.parse_args()

    images = []
    images += node("uboot", "U-Boot image", a.u_boot, "standalone",
                   UBOOT_ADDR, UBOOT_ADDR, "u-boot")
    images += node("fdt", "U-Boot FDT", a.u_boot_dtb, "flat_dt")
    images += node("tee", "Trusted Execution Environment", a.tee, "tee",
                   TEE_ADDR, TEE_ADDR, "tee")
    images += node("atf", "ARM Trusted Firmware", a.bl31, "firmware",
                   BL31_ADDR, BL31_ADDR, "arm-trusted-firmware")
    for name, desc, f, load, os_ in BLOBS:
        images += node(name, desc, os.path.join(a.blobs, f), "firmware",
                       load, load, os_)

    seg_dir = os.path.join(a.blobs, "fit-elf")
    with open(os.path.join(seg_dir, "manifest.json")) as f:
        manifest = json.load(f)
    if manifest.get("version") != 1:
        sys.exit("fit.py: unsupported manifest version %s" %
                 manifest.get("version"))
    found = {}
    for image in manifest["images"]:
        for seg in image["segments"]:
            if seg["name"] not in SEGMENTS:
                continue
            entry = seg.get("entry")
            found[seg["name"]] = node(
                seg["name"], SEGMENTS[seg["name"]],
                os.path.join(seg_dir, seg["file"]), "firmware",
                addr(seg["load"]), None if entry is None else addr(entry),
                # Only the segments the SPL jumps to carry an os.
                image["os"] if entry is not None else None, image["arch"])
    missing = sorted(set(SEGMENTS) - set(found))
    if missing:
        sys.exit("fit.py: %s not in %s/manifest.json" %
                 (" ".join(missing), seg_dir))
    for name in SEGMENTS:
        images += found[name]
    images += node("tos_fdt", "TOS FDT config", a.tos_fw_config, "firmware",
                   TOS_FW_CONFIG_ADDR, TOS_FW_CONFIG_ADDR)

    its = ["/dts-v1/;", "", "/ {",
           '\tdescription = "Shikra SPL FIT";',
           "\t#address-cells = <1>;", "", "\timages {"]
    its += images
    its += ["\t};", "", "\tconfigurations {", '\t\tdefault = "conf";']
    its += conf("conf", "post-ddr", POST_DDR, "fdt")
    its += conf("pre-ddr", "pre-ddr", PRE_DDR)
    its += ["\t};", "};", ""]
    with open(a.output, "w") as f:
        f.write("\n".join(its))


if __name__ == "__main__":
    main()
