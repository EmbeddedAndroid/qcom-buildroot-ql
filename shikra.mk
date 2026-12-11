################################################################################
# shikra.mk: build system for the Qualcomm Shikra IQS EVK
#
# Produces two independent boot artifacts:
#
#   EFI path  (default):
#     shikra/output/efi.bin      FAT image containing uki.efi (UKI)
#
#   Boot-image path:
#     shikra/output/xbl.elf      U-Boot SPL with a qtestsign test signature
#                                (xbl partition)
#     shikra/output/uefi.elf     FIT image with the pre-DDR and post-DDR
#                                configurations (uefi partition)
#
# Boot sequence: PBL -> U-Boot SPL -> TF-A BL31 -> OP-TEE OS -> U-Boot -> Linux
# The SPL replaces XBL: PBL loads it from the xbl partition into boot IMEM.
# The SPL reads the FIT from the uefi partition, loads the "pre-ddr"
# configuration (PMIC, DDR and ECC settings, SHRM, QcLib) and trains DDR, then
# loads the "post-ddr" one (BL31, OP-TEE, U-Boot, RPM, the OP-TEE partition
# manifest) and enters BL31. No image needs a QTI signature. OP-TEE runs as an
# FF-A secure partition under the TF-A EL3 SPMC. Linux runs at EL2.
#
# Main targets
# -----------------------------------------------------------------------------
#   all            Build OP-TEE OS, TF-A, U-Boot, the FIT, Linux, Buildroot,
#                  and efi.bin
#   clean          Clean all components
#
#   uki            (Re)build the UKI FAT image from Linux + Buildroot initramfs
#   bootimage      Build xbl.elf (SPL) and uefi.elf (FIT) via optee-os, tfa,
#                  u-boot, spl, fit
#
#   optee-os       Build OP-TEE OS
#   tfa            Build TF-A BL31 and the OP-TEE partition manifest
#   u-boot         Build U-Boot SPL and U-Boot proper
#   qtestsign-fetch  Clone qtestsign (auto-invoked by spl)
#   spl            Sign the SPL with qtestsign into xbl.elf
#   fit            Assemble the FIT into uefi.elf
#   linux          Build the kernel and the board DTB
#   linux-defconfig Configure the kernel (auto-invoked by linux if needed)
#   buildroot      Build the root filesystem (via common.mk)
#
#   fetch-blobs    Download the Shikra boot binaries and generate the eMMC
#                  partition tables (no Yocto build)
#   yocto          Clone meta-qcom and build the OE shikra-evk-open-fw image
#                  via kas
#   flash-bootimage   Flash xbl.elf + uefi.elf via QDL (with the stock boot
#                  firmware)
#   flash-uki      Flash the updated efi.bin via QDL
#   flash-yocto    Flash the complete unmodified Yocto release image via QDL
#   flash-lava     Package a combined loader + kernel tarball and flash a remote
#                  lab board via LAVA (the counterpart of flash-bootimage+flash-uki)
#   flash-lava-yocto  Package the COMPLETE Yocto release for LAVA (counterpart of
#                  flash-yocto; includes rootfs.img)
#   flash-lava-test   Flash a lab board via LAVA and run shikra/lava/test-plan
#   *-clean        Per-component clean targets
#
# Configurable variables (override on the command line or in the environment)
# -----------------------------------------------------------------------------
#   LINUX_DEFCONFIG       Kernel defconfig to apply (default: defconfig)
#   U-BOOT_CONFIG         U-Boot defconfig (default: qcom_shikra_spl_defconfig)
#   TF_A_FLAGS            Flags passed to the TF-A make invocation
#   LINUX_CMDLINE         Kernel command line embedded in the UKI
#   EFI_BIN_SIZE          Size of the generated FAT32 image (default: 512M)
################################################################################

################################################################################
# Platform
################################################################################
PLATFORM            = shikra
OPTEE_OS_PLATFORM   = qcom-shikra

################################################################################
# Compilation settings
# All worlds are AArch64-only on this platform.
################################################################################
override COMPILE_NS_USER   := 64
override COMPILE_NS_KERNEL := 64
override COMPILE_S_USER    := 64
override COMPILE_S_KERNEL  := 64

################################################################################
# OP-TEE OS settings
################################################################################
# Info level, so OP-TEE prints its version at boot. Set before the common.mk
# include so its ?= default (3, DEBUG) does not win.
CFG_TEE_CORE_LOG_LEVEL ?= 2

################################################################################
# Buildroot package selection
################################################################################

# Serial console: Qualcomm GENI UART, not PL011 (overrides common.mk default)
BR2_TARGET_GENERIC_GETTY_PORT := ttyMSM0

# QRTR userspace and the FastRPC daemon, started by the shikra/overlay init
# scripts: tqftpserv serves the DSP runtime from the apps rootfs, cdsprpcd
# serves the FastRPC clients. qrtr-ns stays idle next to the name service
# of the kernel.
BR2_PACKAGE_QRTR_EXT      = y
BR2_PACKAGE_TQFTPSERV_EXT = y
BR2_PACKAGE_FASTRPC_EXT   = y

# Both ports (eth0 5d00000.ethernet, eth1 5d20000.ethernet) take a DHCP
# lease at boot, from shikra/overlay/etc/network/interfaces.

# Tools of the qcom-linux-testkit suites of the test plan: ethtool and
# iperf3 (Ethernet), rngtest (qcom_hwrng); iproute2 for network namespaces.
BR2_PACKAGE_IPROUTE2      = y
BR2_PACKAGE_ETHTOOL       = y
BR2_PACKAGE_IPERF3        = y
BR2_PACKAGE_RNG_TOOLS     = y

# The test packages come from qcom/test.mk (TEST=y), for the tests
# shikra/lava/test-plan runs.
QCOM_TESTS ?= boot-handoff kernel-health cpufreq-policy remoteproc-smoke \
	      fastrpc optee-xtest

# Root filesystem: compressed CPIO for use as initramfs
BR2_TARGET_GENERIC_ISSUE     = "OP-TEE embedded distrib for $(PLATFORM)"
BR2_TARGET_ROOTFS_CPIO       = y
BR2_TARGET_ROOTFS_CPIO_GZIP  = y

# TF-A, Linux, U-Boot and OP-TEE are built outside of Buildroot; the OP-TEE
# client, xtest and examples come from the br-ext packages. No kernel
# modules: linux-defconfig sets CONFIG_MODULES=n.
BR2_LINUX_KERNEL              = n
# Overlay: the init scripts plus what the linux-firmware and dsp-runtime
# targets stage (see below).
BR2_ROOTFS_OVERLAY            = $(OVERLAY_DIR)
BR2_TARGET_ARM_TRUSTED_FIRMWARE = n
BR2_TARGET_OPTEE_OS           = n
BR2_TARGET_UBOOT              = n
BR2_PACKAGE_OPTEE_CLIENT      = n
BR2_PACKAGE_OPTEE_TEST        = n
BR2_PACKAGE_OPTEE_EXAMPLES    = n
BR2_PACKAGE_OPTEE_BENCHMARK   = n

################################################################################
# Paths to repositories and tooling
################################################################################
TF_A_PATH    ?= $(ROOT)/arm-trusted-firmware
U-BOOT_PATH  ?= $(ROOT)/u-boot
LINUX_PATH   ?= $(ROOT)/linux

OVERLAY_DIR  = $(CURDIR)/shikra/overlay

# Boot binaries and partition tables (fetch-blobs): the SPL links one of the
# boot binaries and the FIT carries others, so the build needs them too.
BLOBS_VERSION  = 00106
# Pinned: qcom-ptool has no release tags and its platform-source format
# drifts on the default branch. Bump this deliberately (and re-test).
PTOOL_REVISION = 41cbac4b5fe8de3f30b74dac0e1e3de78f226d30
BLOBS_DIR      = $(CURDIR)/shikra/blobs
BLOBS_STAMP    = $(BLOBS_DIR)/.fetch-complete-$(BLOBS_VERSION)-$(PTOOL_REVISION)

include common.mk
include toolchain.mk
include qcom/test.mk

# common.mk passes CFG_IN_TREE_EARLY_TAS to OP-TEE on the make command line,
# which turns the platform target.mk's '+= qcom_pas/...' into a no-op. Append
# the qcom_pas PAS TA here (after the include) so it is embedded as an early TA
# and advertised on the TEE bus; qcom_pas_tee (Linux) needs it to bind the PAS
# remoteprocs.
CFG_IN_TREE_EARLY_TAS += qcom_pas/cff7d191-7ca0-4784-af13-48223b9a4fbe

# TZDRAM is 0xa1600000-0xa38fffff, the range the Shikra reserved memory and
# the TF-A XPU configuration give OP-TEE: keep its TEE RAM to 2 MiB.
OPTEE_OS_COMMON_EXTRA_FLAGS += CFG_TEE_RAM_VA_SIZE=0x00200000

# Buildroot rejects PATH entries containing spaces (Windows paths from WSL).
export PATH := $(shell echo "$$PATH" | tr ':' '\n' | grep -v ' ' | tr '\n' ':' | sed 's/:$$//')

################################################################################
# Top-level targets
################################################################################
.PHONY: all clean

all: optee-os tfa u-boot spl fit linux buildroot uki

clean: tfa-clean optee-os-clean u-boot-clean linux-clean buildroot-clean

.PHONY: help
help:
	@echo "Qualcomm Shikra IQS EVK build system"
	@echo ""
	@echo "Output targets  (write files to shikra/output/)"
	@echo "  make uki"
	@echo "    Intermediate: linux, buildroot"
	@echo "    Produces:     shikra/output/efi.bin  - FAT32 image with UKI (EFI boot path)"
	@echo ""
	@echo "  make bootimage"
	@echo "    Intermediate: optee-os, tfa, u-boot"
	@echo "    Produces:     shikra/output/xbl.elf  - U-Boot SPL, qtestsign test signature"
	@echo "                  shikra/output/uefi.elf - FIT: pre-DDR firmware, BL31, OP-TEE, U-Boot"
	@echo ""
	@echo "Top-level targets"
	@echo "  all            Build OP-TEE OS, TF-A, U-Boot, the FIT, Linux, Buildroot, efi.bin"
	@echo "  clean          Clean all components"
	@echo ""
	@echo "Component targets"
	@echo "  optee-os       Build OP-TEE OS"
	@echo "  tfa            Build TF-A BL31 and the OP-TEE partition manifest"
	@echo "  u-boot         Build U-Boot SPL + U-Boot (\$$(U-BOOT_CONFIG) + tfa-optee.config)"
	@echo "  qtestsign-fetch  Clone qtestsign (auto-invoked by spl)"
	@echo "  spl            Sign the SPL into xbl.elf (qtestsign, sbl1)"
	@echo "  fit            Assemble the FIT into uefi.elf"
	@echo "  linux          Build the kernel + the board DTB (runs linux-defconfig if .config is absent)"
	@echo "  linux-defconfig  Apply \$$(LINUX_DEFCONFIG) and the shikra config (TEE/OP-TEE/KVM, MODULES=n)"
	@echo "  buildroot      Build the root filesystem"
	@echo "  linux-firmware Stage the Linux firmware into shikra/overlay (auto-invoked by buildroot)"
	@echo "  dsp-runtime    Stage the CDSP FastRPC runtime into shikra/overlay (likewise)"
	@echo "  uki            Rebuild Buildroot rootfs + kernel, build UKI, write shikra/output/efi.bin"
	@echo ""
	@echo "Boot-image targets"
	@echo "  bootimage      Build xbl.elf (SPL) + uefi.elf (FIT)"
	@echo ""
	@echo "Flash targets"
	@echo "  flash-bootimage  Flash xbl.elf + uefi.elf via QDL (with the stock boot firmware)"
	@echo "                 Missing files are auto-copied from the Yocto flash directory if present,"
	@echo "                 otherwise run 'make fetch-blobs' or copy them manually to shikra/input/"
	@echo "  flash-uki      Flash efi.bin via QDL"
	@echo "                 Same fallback logic as flash-bootimage for missing input files"
	@echo "  flash-yocto    Flash the complete unmodified Yocto release via QDL"
	@echo "  flash-lava     Package loader + kernel into a flat tarball and flash a"
	@echo "                 remote lab board via LAVA instead of local USB QDL."
	@echo "                 Output: shikra/output/shikra-flash.qcomflash.tar.gz"
	@echo "                 (combines what flash-bootimage + flash-uki flash; no rootfs)"
	@echo "  flash-lava-yocto  Package the COMPLETE Yocto release (incl. rootfs.img)"
	@echo "                 for LAVA (shikra/output/shikra-yocto.qcomflash.tar.gz);"
	@echo "                 the LAVA counterpart of flash-yocto (needs 'make yocto')"
	@echo "  flash-lava-test  Flash a remote lab board via LAVA AND run the"
	@echo "                 test-definitions suite of shikra/lava/test-plan; see qcom/lava/README.md"
	@echo ""
	@echo "Firmware blob targets (alternative to 'make yocto')"
	@echo "  fetch-blobs    Download the Shikra boot binaries directly, no Yocto build needed"
	@echo "                 Sources: softwarecenter.qualcomm.com + qcom-ptool"
	@echo "                 Output: shikra/blobs/  (the build and the flash targets use it)"
	@echo "                 Lookup order: shikra/input/ -> Yocto deploy dir -> shikra/blobs/"
	@echo "  fetch-blobs-clean  Remove shikra/blobs/"
	@echo ""
	@echo "Yocto targets"
	@echo "  yocto          Clone meta-qcom (if absent) and build the OE shikra-evk-open-fw image via kas"
	@echo "                 Output: yocto/build/tmp/deploy/images/shikra-evk-open-fw/"
	@echo "  yocto-clean    Remove the cloned meta-qcom directory"
	@echo ""
	@echo "Clean targets"
	@echo "  optee-os-clean, tfa-clean, u-boot-clean, linux-clean,"
	@echo "  buildroot-clean, uki-clean, bootimage-clean, yocto-clean"
	@echo ""
	@echo "Configurable variables (override on the command line or in the environment)"
	@echo "  LINUX_DEFCONFIG       Kernel defconfig                    (default: defconfig)"
	@echo "  U-BOOT_CONFIG         U-Boot defconfig                    (default: qcom_shikra_spl_defconfig)"
	@echo "  TF_A_FLAGS            Flags for TF-A make                 (default: PLAT=shikra_evk SPD=spmd ...)"
	@echo "  LINUX_CMDLINE         Kernel command line in UKI          (default: root=/dev/ram0 rw console=ttyMSM0 ...)"
	@echo "  EFI_BIN_SIZE          Size of the FAT32 image             (default: 512M)"

################################################################################
# OP-TEE OS
################################################################################
.PHONY: optee-os optee-os-clean

optee-os: optee-os-common

optee-os-clean: optee-os-clean-common

################################################################################
# ARM Trusted Firmware: BL31 only
#
# The SPL takes the place of BL2, so only BL31 is built, with the SPMC at EL3
# (OP-TEE runs as an FF-A secure partition), and the OP-TEE partition manifest
# the SPL loads next to it. BL32 names OP-TEE: without it the EL3 SPMC
# builds the TF-A Test Secure Payload, which Shikra does not support.
#
# Generates:
#   arm-trusted-firmware/build/shikra_evk/release/bl31.bin
#   arm-trusted-firmware/build/shikra_evk/release/fdts/shikra_tos_fw_manifest.dtb
################################################################################
TF_A_EXPORTS  = CROSS_COMPILE="$(AARCH64_CROSS_COMPILE)"
TF_A_FLAGS   ?= PLAT=shikra_evk SPD=spmd SPMD_SPM_AT_SEL2=0 SPMC_AT_EL3=1

BL31_BIN      = $(TF_A_PATH)/build/shikra_evk/release/bl31.bin
TOS_FW_DTB    = $(TF_A_PATH)/build/shikra_evk/release/fdts/shikra_tos_fw_manifest.dtb
BL32_BIN      = $(OPTEE_OS_PATH)/out/arm/core/tee-raw.bin

.PHONY: tfa tfa-clean

tfa: optee-os
	$(TF_A_EXPORTS) $(MAKE) -C $(TF_A_PATH) -j$(shell nproc) $(TF_A_FLAGS) \
		BL32=$(BL32_BIN) bl31 dtbs

tfa-clean:
	$(TF_A_EXPORTS) $(MAKE) -C $(TF_A_PATH) $(TF_A_FLAGS) BL32=$(BL32_BIN) clean

################################################################################
# U-Boot
#
# One build of $(U-BOOT_CONFIG) and board/qualcomm/tfa-optee.config makes
# both the SPL and U-Boot proper (at 0x9f400000). The SPL links the XBL
# security library qc_sec.mbn of the boot binaries, which it expects at the
# top of the U-Boot tree.
################################################################################
U-BOOT_EXPORTS       = CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"
U-BOOT_CONFIG       ?= qcom_shikra_spl_defconfig
U-BOOT_FRAGMENTS    ?= tfa-optee.config

SPL_ELF       = $(U-BOOT_PATH)/spl/u-boot-spl.elf
U_BOOT_NODTB  = $(U-BOOT_PATH)/u-boot-nodtb.bin
U_BOOT_DTB    = $(U-BOOT_PATH)/u-boot.dtb
MKIMAGE       = $(U-BOOT_PATH)/tools/mkimage

.PHONY: u-boot u-boot-clean

u-boot: $(BLOBS_STAMP)
	cp $(BLOBS_DIR)/qc_sec.mbn $(U-BOOT_PATH)/qc_sec.mbn
	$(U-BOOT_EXPORTS) $(MAKE) -C $(U-BOOT_PATH) $(U-BOOT_CONFIG) $(U-BOOT_FRAGMENTS)
	$(U-BOOT_EXPORTS) $(MAKE) -C $(U-BOOT_PATH) -j$(shell nproc)

u-boot-clean:
	$(U-BOOT_EXPORTS) $(MAKE) -C $(U-BOOT_PATH) clean
	rm -f $(U-BOOT_PATH)/qc_sec.mbn

################################################################################
# SPL and FIT
#
#   spl  signs the SPL with an MBN v6 test signature as an SBL1 image into
#        shikra/output/xbl.elf (xbl partition).
#   fit  assembles shikra/output/uefi.elf (uefi partition) from the ITS
#        shikra/fit.py writes: the pre-DDR blobs of the boot binaries
#        (fit-elf/manifest.json gives the addresses of the SHRM, QcLib and
#        RPM segments), BL31, OP-TEE, U-Boot and its DTB, and the OP-TEE
#        partition manifest. mkimage -E puts the image data after the FIT
#        structure, where the SPL reads it.
################################################################################
QTESTSIGN_PATH ?= $(ROOT)/qtestsign
QTESTSIGN_REPO ?= https://github.com/msm8916-mainline/qtestsign
QTESTSIGN_REV  ?= 0eef3b552b1ada848f22bad38ab2e40407307c5b
FIT_ITS         = $(CURDIR)/shikra/output/uefi.its
# The xbl and uefi partitions of the eMMC layout, in bytes.
XBL_PART_SIZE   = 4194304
UEFI_PART_SIZE  = 28311552

.PHONY: qtestsign-fetch spl fit

qtestsign-fetch:
	git init -q $(QTESTSIGN_PATH)
	git -C $(QTESTSIGN_PATH) cat-file -e $(QTESTSIGN_REV) 2>/dev/null || \
		git -C $(QTESTSIGN_PATH) fetch -q $(QTESTSIGN_REPO) $(QTESTSIGN_REV)
	git -C $(QTESTSIGN_PATH) checkout -q $(QTESTSIGN_REV)

spl: u-boot qtestsign-fetch
	@mkdir -p $(CURDIR)/shikra/output
	python3 $(QTESTSIGN_PATH)/qtestsign.py -v6 sbl1 \
		-o $(CURDIR)/shikra/output/xbl.elf $(SPL_ELF)
	@[ $$(stat -c %s $(CURDIR)/shikra/output/xbl.elf) -le $(XBL_PART_SIZE) ] || \
		{ echo "ERROR: xbl.elf does not fit in the xbl partition"; exit 1; }

fit: optee-os tfa u-boot $(BLOBS_STAMP)
	@mkdir -p $(CURDIR)/shikra/output
	python3 $(CURDIR)/shikra/fit.py -o $(FIT_ITS) --blobs $(BLOBS_DIR) \
		--bl31 $(BL31_BIN) --tee $(BL32_BIN) --tos-fw-config $(TOS_FW_DTB) \
		--u-boot $(U_BOOT_NODTB) --u-boot-dtb $(U_BOOT_DTB)
	$(MKIMAGE) -E -f $(FIT_ITS) $(CURDIR)/shikra/output/uefi.elf
	@[ $$(stat -c %s $(CURDIR)/shikra/output/uefi.elf) -le $(UEFI_PART_SIZE) ] || \
		{ echo "ERROR: uefi.elf does not fit in the uefi partition"; exit 1; }

################################################################################
# Linux kernel
#
# linux-defconfig applies $(LINUX_DEFCONFIG) and the options below; linux runs
# it when there is no .config. All drivers on the boot path must be built in:
# the rootfs is a RAM initramfs embedded in the UKI with no module
# autoloading, so linux-defconfig disables CONFIG_MODULES and linux fails if
# one of LINUX_ON_CONFIGS is not built in.
#
# LINUX_ON_CONFIGS: the Shikra clock, pinctrl and interconnect drivers the
# eMMC and the console need, the TEE with the FF-A transport (OP-TEE is an
# FF-A secure partition), and the PAS remoteprocs with the OP-TEE backend.
# WATCHDOG_SYSFS: the watchdog attributes in sysfs the qcom-linux-testkit
# watchdog suite reads.
# LINUX_OFF_CONFIGS: linux fails if one of them is set.
#   ARM_SMCCC_SOC_ID: the SMCCC SoC ID device registers before the Qualcomm
#   socinfo device and takes soc0, whose soc_id then reads jep106:0070:<id>.
#
# Generates:
#   linux/arch/arm64/boot/vmlinuz.efi
#   linux/arch/arm64/boot/dts/qcom/shikra-iqs-evk-el2.dtb
################################################################################
LINUX_EXPORTS     = ARCH=arm64 CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"
LINUX_DEFCONFIG  ?= defconfig
LINUX_ON_CONFIGS  = ARM_FFA_TRANSPORT TEE OPTEE QCOM_SCM QCOM_SMEM QCOM_SOCINFO \
	CLK_SHIKRA_GCC PINCTRL_SHIKRA INTERCONNECT_QCOM_SHIKRA \
	REMOTEPROC QCOM_Q6V5_PAS QCOM_SYSMON QCOM_PAS QCOM_PAS_TEE \
	MMC_SDHCI_MSM SERIAL_QCOM_GENI SERIAL_QCOM_GENI_CONSOLE WATCHDOG_SYSFS
LINUX_OFF_CONFIGS = ARM_SMCCC_SOC_ID
LINUX_DT_MODEL    = Qualcomm Technologies, Inc. Shikra IQS EVK

.PHONY: linux-defconfig linux linux-clean

linux-defconfig:
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) mrproper
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) $(LINUX_DEFCONFIG)
	$(LINUX_EXPORTS) $(LINUX_PATH)/scripts/config --file $(LINUX_PATH)/.config \
		-d QCOMTEE \
		-e DEVTMPFS \
		-e EFI \
		-e EFI_STUB \
		-e EFI_ZBOOT \
		-e VIRTUALIZATION \
		-e KVM \
		-d LOCALVERSION_AUTO \
		-d MODULES \
		$(addprefix -d ,$(LINUX_OFF_CONFIGS)) $(addprefix -e ,$(LINUX_ON_CONFIGS))
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) olddefconfig

linux:
	@if [ ! -f $(LINUX_PATH)/.config ]; then $(MAKE) linux-defconfig; fi
	@for c in $(LINUX_ON_CONFIGS); do \
		grep -qx "CONFIG_$$c=y" $(LINUX_PATH)/.config || \
		{ echo "ERROR: CONFIG_$$c is not built in: run 'make linux-defconfig'"; exit 1; }; \
	done
	@for c in $(LINUX_OFF_CONFIGS); do \
		! grep -q "^CONFIG_$$c=" $(LINUX_PATH)/.config || \
		{ echo "ERROR: CONFIG_$$c is set: run 'make linux-defconfig'"; exit 1; }; \
	done
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) -j$(shell nproc) \
		Image vmlinuz.efi qcom/shikra-iqs-evk-el2.dtb
	$(LINUX_PATH)/scripts/dtc/dtc -q -I dtb -O dts $(LINUX_DTB) | \
		grep -qF 'model = "$(LINUX_DT_MODEL)";' || \
		{ echo "ERROR: $(LINUX_DTB) is not the $(LINUX_DT_MODEL)"; exit 1; }

linux-clean:
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) clean

################################################################################
# linux-firmware: the firmware the board's Linux drivers load
#
# Staged into shikra/overlay/lib/firmware/ from the linux-firmware tag
# meta-qcom ships, with the licences and notices they come under:
#   qcom/shikra/qupv3fw.elf   the QUP serial engines Linux loads (the HDMI
#                             bridge on i2c4, the TPM on spi5); not the
#                             qupv3fw.elf of the boot binaries, which is the
#                             image of the qupfw partition
#   qcom/shikra/cdsp*, lpaicp*  the CDSP and the LPASS (audio) DSP
#   qcom/shikra/a704_zap.mbn, qcom/a702_sqe.fw  the Adreno 704
#   qcom/shikra/shikra-iqs-evk-tplg.bin  the AudioReach topology
#   qcom/vpu/ar50lt_p1_gen2_s6.mbn  the video codec
#   qca/apbtfw11.tlv, apnv11.bin  the WCN3988 Bluetooth
#   ath10k/WCN3990/hw1.0/     the WCN3988 Wi-Fi
# The modem (qcom/shikra/cqs/qdsp6sw.mbn) is left out: it needs rmtfs.
#
# dsp-runtime: the FastRPC runtime of the CDSP (fastrpc_shell_3, skels) and
# the conf.d yaml that maps the DT model to it, staged into
# shikra/overlay/usr/share/qcom/ from linux-msm/dsp-binaries. The CDSP only
# loads a shell or skel whose segment hashes its signed image carries, so
# DSP_TAG is a release with the runtime of the cdsp.mbn in FW_SRCREV
# (CDSP.VT.2.4.3-00131-SHIKRA-2).
#
# verify-blobs checks that pair, and every staged file against
# shikra/firmware.sha256.
################################################################################
# GitLab serves partial clones; git.kernel.org sends the whole tree.
FW_REPO       ?= https://gitlab.com/kernel-firmware/linux-firmware.git
# Tag 20261124.
FW_SRCREV     ?= c46910a4cbd8332ac45205424c5383dfbcb99ac5
FW_LICENSES    = LICENSE.qcom LICENSE.qcom-2 NOTICE.qcom \
		 LICENSE.QualcommAtheros_ath10k NOTICE.qca
FW_BLOBS       = $(addprefix qcom/shikra/,qupv3fw.elf cdsp.mbn cdspr.jsn lpaicp.mbn \
		   lpaicp_dtb.mbn lpaicpr.jsn a704_zap.mbn shikra-iqs-evk-tplg.bin) \
		 qcom/a702_sqe.fw qcom/vpu/ar50lt_p1_gen2_s6.mbn \
		 $(addprefix qca/,apbtfw11.tlv apnv11.bin) \
		 $(addprefix ath10k/WCN3990/hw1.0/,board-2.bin firmware-5.bin)
FW_FILES       = $(foreach f,$(FW_LICENSES),LICENSES/$(f):$(f)) \
		 $(foreach f,$(FW_BLOBS),$(f):$(f))
FW_CLONE_DIR   = $(BLOBS_DIR)/linux-firmware
FW_SHA256      = $(CURDIR)/shikra/firmware.sha256
DSP_REPO      ?= https://github.com/linux-msm/dsp-binaries.git
DSP_TAG       ?= 20261124
DSP_CLONE_DIR  = $(BLOBS_DIR)/dsp-binaries
DSP_SHARE_DIR  = $(OVERLAY_DIR)/usr/share/qcom

.PHONY: linux-firmware linux-firmware-clean dsp-runtime dsp-runtime-clean verify-blobs

buildroot: verify-blobs

linux-firmware:
	@mkdir -p $(BLOBS_DIR)
	git -C $(FW_CLONE_DIR) cat-file -e $(FW_SRCREV) 2>/dev/null || { \
		rm -rf $(FW_CLONE_DIR) && \
		git init -q $(FW_CLONE_DIR) && \
		git -C $(FW_CLONE_DIR) fetch -q --depth=1 --filter=blob:none $(FW_REPO) $(FW_SRCREV); }
	git -C $(FW_CLONE_DIR) sparse-checkout set --no-cone \
		$(foreach f,$(FW_FILES),/$(firstword $(subst :, ,$(f))))
	git -C $(FW_CLONE_DIR) checkout -q $(FW_SRCREV)
	rm -rf $(OVERLAY_DIR)/lib
	for f in $(FW_FILES); do \
		install -D -m 0644 $(FW_CLONE_DIR)/$${f%%:*} $(OVERLAY_DIR)/lib/firmware/$${f#*:} || exit 1; \
	done

linux-firmware-clean:
	rm -rf $(FW_CLONE_DIR) $(OVERLAY_DIR)/lib

dsp-runtime:
	@mkdir -p $(BLOBS_DIR)
	[ "$$(git -C $(DSP_CLONE_DIR) describe --tags --exact-match 2>/dev/null)" = $(DSP_TAG) ] || { \
		rm -rf $(DSP_CLONE_DIR) && \
		git clone -q --depth=1 --filter=blob:none --no-checkout --branch $(DSP_TAG) \
			$(DSP_REPO) $(DSP_CLONE_DIR); }
	git -C $(DSP_CLONE_DIR) sparse-checkout set scripts shikra
	git -C $(DSP_CLONE_DIR) checkout -q
	rm -rf $(OVERLAY_DIR)/usr
	@# The IQS EVK links to the runtime of the CQS EVK.
	grep -E '^(Install: .*/Shikra-CQS|(Machine|Reuse): .*/Shikra-IQS)-EVK' \
		$(DSP_CLONE_DIR)/config.txt > $(BLOBS_DIR)/dsp-config.txt
	cd $(DSP_CLONE_DIR) && ./scripts/install.sh $(BLOBS_DIR)/dsp-config.txt $(DSP_SHARE_DIR)
	grep -rqF '"$(LINUX_DT_MODEL)":' $(DSP_SHARE_DIR)/conf.d

dsp-runtime-clean:
	rm -rf $(DSP_CLONE_DIR) $(OVERLAY_DIR)/usr

verify-blobs: linux-firmware dsp-runtime
	python3 $(CURDIR)/qcom/scripts/dsp-runtime-check.py $(DSP_CLONE_DIR) \
		$(OVERLAY_DIR)/lib/firmware/qcom/shikra/cdsp.mbn:$(DSP_SHARE_DIR)/shikra/Qualcomm/Shikra-IQS-EVK/dsp/cdsp
	cd $(OVERLAY_DIR) && sha256sum --quiet -c $(FW_SHA256)
	@[ $$(cd $(OVERLAY_DIR) && find lib usr -type f | wc -l) -eq $$(wc -l < $(FW_SHA256)) ] || \
		{ echo "ERROR: $(OVERLAY_DIR) and $(FW_SHA256) list different files"; exit 1; }

################################################################################
# UKI: Unified Kernel Image (efi.bin)
#
# Bundles the kernel, DTB, initramfs, and command line into a single EFI
# binary using ukify, then builds a fresh FAT32 image holding it both as
#   EFI/Linux/uki.efi       Unified Kernel Image
#   EFI/BOOT/bootaa64.efi   the removable-media fallback boot entry, which
#                           U-Boot's bootefi bootmgr starts
# with 512-byte sectors, the eMMC block size.
#
# Host dependencies:
#   apt install systemd-ukify mtools dosfstools
#
# Generates:
#   shikra/output/efi.bin   FAT32 image (512 MiB)
################################################################################
LINUX_IMAGE   = $(LINUX_PATH)/arch/arm64/boot/vmlinuz.efi
LINUX_DTB     = $(LINUX_PATH)/arch/arm64/boot/dts/qcom/shikra-iqs-evk-el2.dtb
BR_INITRAMFS  = $(ROOT)/out-br/images/rootfs.cpio.gz
UKI_STUB      = $(CURDIR)/shikra/ukify/linuxaa64.efi.stub
EFI_BIN_SIZE  = 512M

LINUX_CMDLINE ?= \
	root=/dev/ram0 rw \
	console=ttyMSM0,115200 \
	earlycon \
	qcom_scm.download_mode=1

.PHONY: uki uki-clean

uki: linux buildroot
	@mkdir -p $(CURDIR)/shikra/output
	rm -f $(LINUX_PATH)/uki.efi $(CURDIR)/shikra/output/efi.bin
	ukify build \
		--linux=$(LINUX_IMAGE) \
		--initrd=$(BR_INITRAMFS) \
		--cmdline='$(strip $(LINUX_CMDLINE))' \
		--efi-arch=aa64 \
		--stub=$(UKI_STUB) \
		--os-release=@/etc/os-release \
		--devicetree=$(LINUX_DTB) \
		--output=$(LINUX_PATH)/uki.efi
	truncate -s $(EFI_BIN_SIZE) $(CURDIR)/shikra/output/efi.bin
	mkfs.fat -F 32 -S 512 $(CURDIR)/shikra/output/efi.bin
	mmd -i $(CURDIR)/shikra/output/efi.bin ::/EFI
	mmd -i $(CURDIR)/shikra/output/efi.bin ::/EFI/BOOT
	mmd -i $(CURDIR)/shikra/output/efi.bin ::/EFI/Linux
	mcopy -i $(CURDIR)/shikra/output/efi.bin $(LINUX_PATH)/uki.efi ::/EFI/Linux/uki.efi
	mcopy -i $(CURDIR)/shikra/output/efi.bin $(LINUX_PATH)/uki.efi ::/EFI/BOOT/bootaa64.efi

uki-clean:
	rm -f $(LINUX_PATH)/uki.efi $(CURDIR)/shikra/output/efi.bin

################################################################################
# Loader image (xbl.elf + uefi.elf)
################################################################################
.PHONY: bootimage bootimage-clean

bootimage: optee-os tfa u-boot spl fit

bootimage-clean: tfa-clean optee-os-clean u-boot-clean
	rm -f shikra/output/xbl.elf shikra/output/uefi.elf $(FIT_ITS)

################################################################################
# Flash helpers
#
# Both targets resolve their input files shikra/input/ -> Yocto deploy ->
# shikra/blobs/ ('make fetch-blobs'), copy them next to the build outputs in
# shikra/output/ and run qdl there with the board in EDL. The targets write a
# subset of the eMMC user area, rawprogram0.xml:
#
#   flash-bootimage   rawprogram0-boot.xml: the partition tables of the
#                  qcom-ptool shikra-evk eMMC layout (PTOOL_REVISION, the one
#                  meta-qcom flashes; a board with another layout gets its
#                  partitions moved to this one) and the stock boot firmware
#                  with the built xbl.elf and uefi.elf in both slots. The
#                  ddr partition (DDR training data) and the cdt partition
#                  (board configuration, eMMC boot partition 1) are left as
#                  they are: where the layout moves ddr, QcLib finds a bad
#                  checksum and trains DDR again on the next boot. Requires
#                  'make bootimage'.
#
#   flash-uki      rawprogram0-only-kernel.xml: only the efi partition, at
#                  the offset of this layout: run flash-bootimage first, it
#                  writes the partition tables patch0.xml then updates.
#                  Requires shikra/output/efi.bin ('make uki').
#
#   flash-lava     Packages both sets into a single flat tarball
#                  (shikra/output/shikra-flash.qcomflash.tar.gz) and flashes a
#                  REMOTE lab board via LAVA. See shikra/lava/.
#   flash-lava-yocto  The LAVA counterpart of flash-yocto: packages the complete
#                  Yocto release (incl. rootfs.img) as a flat tarball
#                  (shikra/output/shikra-yocto.qcomflash.tar.gz).
################################################################################
FIREHOSE = prog_firehose_ddr.elf

# The stock boot firmware rawprogram0-boot.xml writes besides the built
# xbl.elf and uefi.elf, and the partition tables.
FLASH_BOOT_FW_FILES = \
	xbl_config.elf uefi_dtbs.elf shrm.elf tz.mbn rpm.mbn hypvm.mbn \
	qupv3fw.elf uefi_sec.mbn devcfg_iot.mbn zeros_33sectors.bin

FLASH_BOOTIMAGE_FILES = $(FIREHOSE) rawprogram0.xml patch0.xml \
	gpt_main0.bin gpt_backup0.bin $(FLASH_BOOT_FW_FILES)
FLASH_UKI_FILES = $(FIREHOSE) rawprogram0.xml patch0.xml

# The partitions rawprogram0-boot.xml writes, both slots: the SPL and the FIT,
# and the stock firmware of the other boot partitions, so that the board
# boots the same set whatever it was flashed with before. The SPL looks up the
# QUP firmware by partition name before its console is up, so the partition
# tables are written too.
FLASH_BOOT_PARTS = PrimaryGPT BackupGPT \
	$(foreach p,xbl xbl_config uefi uefi_dtb shrm tz rpm hyp keymaster qupfw \
		uefisecapp devcfg,$(p)_a $(p)_b) toolsfv

# resolve-files <files> <destination>: copy each file from shikra/input/, the
# Yocto flash directory or shikra/blobs/, in that order.
define resolve-files
	@for f in $(1); do \
		if [ -f "$(CURDIR)/shikra/input/$$f" ]; then \
			cp "$(CURDIR)/shikra/input/$$f" "$(2)/$$f"; \
		elif [ -f "$(YOCTO_FLASH)/$$f" ]; then \
			echo "Copying $$f from Yocto flash directory..."; \
			cp "$(YOCTO_FLASH)/$$f" "$(2)/$$f"; \
		elif [ -f "$(BLOBS_DIR)/$$f" ]; then \
			echo "Copying $$f from blobs directory..."; \
			cp "$(BLOBS_DIR)/$$f" "$(2)/$$f"; \
		else \
			echo "ERROR: $$f not found in shikra/input/, $(YOCTO_FLASH), or $(BLOBS_DIR)"; \
			echo "       Run 'make fetch-blobs' or 'make yocto', or copy it manually to shikra/input/"; \
			exit 1; \
		fi; \
	done
endef

define check-bootimage
	@for f in xbl.elf uefi.elf; do \
		[ -f "$(CURDIR)/shikra/output/$$f" ] || \
		{ echo "ERROR: shikra/output/$$f not found: run 'make bootimage' first"; exit 1; }; \
	done
endef

define check-uki
	@if [ ! -f "$(CURDIR)/shikra/output/efi.bin" ]; then \
		echo "ERROR: shikra/output/efi.bin not found"; \
		echo "       Run 'make uki' first to build the UKI image."; \
		exit 1; \
	fi
endef

# rawprogram0-select <dir> <output> <labels>: the entries of the partitions
# <labels> of <dir>/rawprogram0.xml; fails if one of them is missing.
define rawprogram0-select
	@{ printf '<?xml version="1.0" ?>\n<data>\n'; \
	   grep -E ' label="($(subst $() ,|,$(strip $(3))))"' "$(1)/rawprogram0.xml"; \
	   printf '</data>\n'; } > "$(1)/$(2)"
	@[ $$(grep -c '<program ' "$(1)/$(2)") -eq $(words $(3)) ] || \
		{ echo "ERROR: $(2): not every one of $(strip $(3)) is in rawprogram0.xml"; exit 1; }
endef

.PHONY: flash-bootimage flash-uki

flash-bootimage:
	$(check-bootimage)
	$(call resolve-files,$(FLASH_BOOTIMAGE_FILES),$(CURDIR)/shikra/output)
	$(call rawprogram0-select,$(CURDIR)/shikra/output,rawprogram0-boot.xml,$(FLASH_BOOT_PARTS))
	cd $(CURDIR)/shikra/output && \
		qdl --debug --storage emmc $(FIREHOSE) rawprogram0-boot.xml patch0.xml

flash-uki:
	$(check-uki)
	$(call resolve-files,$(FLASH_UKI_FILES),$(CURDIR)/shikra/output)
	$(call rawprogram0-select,$(CURDIR)/shikra/output,rawprogram0-only-kernel.xml,efi)
	cd $(CURDIR)/shikra/output && \
		qdl --debug --storage emmc $(FIREHOSE) rawprogram0-only-kernel.xml patch0.xml

################################################################################
# fetch-blobs: Download the Shikra boot binaries (no Yocto build)
#
# Downloads what the build and the flash targets need from public sources; no
# Qualcomm account required. The boot binaries carry qc_sec.mbn (the SPL links
# it), the blobs of the FIT (fit-elf/ and the PMIC, DDR and ECC settings) and
# the stock boot firmware. The flash targets leave the cdt partition alone, so
# the board keeps the CDT it has and none is fetched.
#
# Sources:
#   softwarecenter.qualcomm.com  boot binaries zip (firehose, xbl_config, ...)
#   github.com/qualcomm-linux/qcom-ptool  GPT tables + rawprogram XMLs
#     (platforms/shikra-evk.yaml, eMMC layout)
#
# Output: shikra/blobs/, a flat directory with the same file names as
# YOCTO_FLASH, plus fit-elf/.
################################################################################
BOOTBIN_BASE   = https://softwarecenter.qualcomm.com/nexus/generic/product/chip/tech-package/SHIKRA_bootbinaries.1.0/shikra_bootbinaries.1.0-test-device-public/$(BLOBS_VERSION)
BOOTBIN_ZIP    = SHIKRA_bootbinaries_$(BLOBS_VERSION).zip
BOOTBIN_URL    = $(BOOTBIN_BASE)/$(BOOTBIN_ZIP)
BOOTBIN_SHA256 = 78f13c5093028389c4040ae453e592ceeaa80f1891135a04058bbbd0abb5f563

PTOOL_REPO     = https://github.com/qualcomm-linux/qcom-ptool.git
PTOOL_DIR      = $(BLOBS_DIR)/qcom-ptool
PTOOL_PLATFORM = shikra-evk
PTOOL_OUT      = $(PTOOL_DIR)/platforms/out/$(PTOOL_PLATFORM)/emmc

.PHONY: fetch-blobs fetch-blobs-clean

fetch-blobs: $(BLOBS_STAMP)

$(BLOBS_STAMP):
	@mkdir -p $(BLOBS_DIR)
	@if ! echo "$(BOOTBIN_SHA256)  $(BLOBS_DIR)/$(BOOTBIN_ZIP)" | sha256sum --quiet -c 2>/dev/null; then \
		echo "Downloading Shikra boot binaries..."; \
		curl --retry 5 -s -S -L $(BOOTBIN_URL) -o $(BLOBS_DIR)/$(BOOTBIN_ZIP) || \
			{ rm -f $(BLOBS_DIR)/$(BOOTBIN_ZIP); exit 1; }; \
	fi
	@echo "$(BOOTBIN_SHA256)  $(BLOBS_DIR)/$(BOOTBIN_ZIP)" | sha256sum -c
	@rm -rf $(BLOBS_DIR)/bootbinaries $(BLOBS_DIR)/fit-elf
	@unzip -q -o $(BLOBS_DIR)/$(BOOTBIN_ZIP) -d $(BLOBS_DIR)/bootbinaries
	@# Boot binaries: firmware ELFs/MBNs/FVs and the FIT blobs, without the
	@# gpt/zeros images (from ptool).
	@find $(BLOBS_DIR)/bootbinaries -path '*/fit-elf' -prune -o -type f \
		\( -name '*.elf' -o -name '*.mbn' -o -name '*.fv' -o -name '*.bin' \
		   -o -name '*.melf' \) \
		! -name 'gpt_*.bin' ! -name 'zeros_*.bin' \
		-exec cp -f {} $(BLOBS_DIR)/ \;
	@cp -r $$(find $(BLOBS_DIR)/bootbinaries -type d -name fit-elf | head -n 1) $(BLOBS_DIR)/fit-elf
	@# Partition tables: GPT bins + rawprogram XMLs via qcom-ptool.
	@if [ "$$(git -C $(PTOOL_DIR) rev-parse HEAD 2>/dev/null)" != "$(PTOOL_REVISION)" ]; then \
		echo "Fetching qcom-ptool @ $(PTOOL_REVISION)..."; \
		rm -rf $(PTOOL_DIR)/.venv && \
		git init -q $(PTOOL_DIR) && \
		git -C $(PTOOL_DIR) fetch -q --depth=1 $(PTOOL_REPO) $(PTOOL_REVISION) && \
		git -C $(PTOOL_DIR) checkout -q --detach FETCH_HEAD || exit 1; \
	fi
	@if [ ! -x $(PTOOL_DIR)/.venv/bin/qcom-ptool ]; then \
		echo "Installing qcom-ptool into venv..."; \
		python3 -m venv $(PTOOL_DIR)/.venv && \
		$(PTOOL_DIR)/.venv/bin/pip install -q --no-cache-dir $(PTOOL_DIR); \
	fi
	cd $(PTOOL_DIR) && .venv/bin/qcom-ptool gen_partition \
		--platform platforms/$(PTOOL_PLATFORM).yaml -C platforms/out
	cd $(PTOOL_OUT) && $(PTOOL_DIR)/.venv/bin/qcom-ptool ptool -x partitions.xml
	find $(PTOOL_OUT) -maxdepth 1 \
		\( -name 'gpt_*.bin' -o -name 'rawprogram*.xml' \
		   -o -name 'patch*.xml' -o -name 'zeros_*.bin' \) \
		-exec cp -f {} $(BLOBS_DIR)/ \;
	@touch $(BLOBS_STAMP)
	@echo "Blobs ready in $(BLOBS_DIR)/"

fetch-blobs-clean:
	rm -rf $(BLOBS_DIR)

################################################################################
# Yocto / kas: OE BSP image for the shikra-evk-open-fw machine
#
# Clones meta-qcom (if not already present) and builds the Qualcomm BSP image
# of the open boot firmware machine via kas.
#
# Generates:
#   yocto/build/tmp/deploy/images/shikra-evk-open-fw/
################################################################################
META_QCOM_DIR  ?= $(CURDIR)/yocto/meta-qcom
YOCTO_DEPLOY    = $(CURDIR)/yocto/build/tmp/deploy/images/shikra-evk-open-fw
YOCTO_FLASH     = $(YOCTO_DEPLOY)/core-image-base-shikra-evk-open-fw.rootfs.qcomflash

.PHONY: yocto flash-yocto yocto-clean

yocto:
	@echo "WARNING: this build fetches and compiles a full Yocto stack."
	@echo "         It can take several hours depending on your machine and network."
	@echo "         For build issues consult: https://github.com/qualcomm-linux/meta-qcom/blob/master/README.md"
	@echo ""
	@if [ ! -d $(META_QCOM_DIR) ]; then \
		mkdir -p yocto; \
		git clone https://github.com/qualcomm-linux/meta-qcom $(META_QCOM_DIR); \
	fi
	KAS_BUILD_DIR=$(CURDIR)/yocto/build kas build $(META_QCOM_DIR)/ci/shikra-evk-open-fw.yml
	mkdir -p $(CURDIR)/yocto/images
	ln -sfn $(YOCTO_FLASH) $(CURDIR)/yocto/images/shikra-evk-open-fw.qcomflash
	@echo ""
	@echo "Yocto build complete. Flash artifacts are at:"
	@echo "  $(YOCTO_DEPLOY)"

# flash-yocto: Flash the complete, unmodified Yocto release image (bootloader,
# firmware, efi.bin and rootfs.img), with no local build artifacts. This
# overwrites what 'make flash-bootimage' / 'make flash-uki' installed.
flash-yocto:
	@if [ ! -f "$(YOCTO_FLASH)/$(FIREHOSE)" ]; then \
		echo "ERROR: Yocto flash image not found at $(YOCTO_FLASH)"; \
		echo "       Run 'make yocto' first to build the release image."; \
		exit 1; \
	fi
	cd $(YOCTO_FLASH) && \
		qdl --debug --storage emmc $(FIREHOSE) rawprogram*.xml patch*.xml

yocto-clean:
	rm -rf $(CURDIR)/yocto/meta-qcom

################################################################################
# flash-lava: Flash the loader + kernel to a lab board via LAVA (not USB).
#
# LAVA fetches a single flat tarball over HTTP onto its worker and runs qdl
# there (deploy: to: qdl + boot: method: qdl, storage: emmc). This target
# assembles that tarball, so one LAVA job flashes what 'flash-bootimage' and
# 'flash-uki' would flash together:
#   qdl prog_firehose_ddr.elf rawprogram0-boot.xml rawprogram0-only-kernel.xml \
#       patch0.xml
# The rootfs is the initramfs inside the UKI; there is no rootfs.img.
# Output: shikra/output/shikra-flash.qcomflash.tar.gz
################################################################################
FLASH_LAVA_DIR           = $(CURDIR)/shikra/output/flash-lava
FLASH_LAVA_TARBALL       = $(CURDIR)/shikra/output/shikra-flash.qcomflash.tar.gz
FLASH_LAVA_YOCTO_TARBALL = $(CURDIR)/shikra/output/shikra-yocto.qcomflash.tar.gz

# Job definitions submitted after packaging (override on the command line, e.g.
# make flash-lava FLASH_LAVA_JOB=path/to/your.yaml).
FLASH_LAVA_JOB       ?= $(CURDIR)/shikra/lava/flash-lava.yaml
FLASH_LAVA_YOCTO_JOB ?= $(CURDIR)/shikra/lava/flash-lava-yocto.yaml

.PHONY: flash-lava flash-lava-package flash-lava-yocto flash-lava-yocto-package

# flash-lava packages the tarball, then hands it to shikra/lava/submit.sh,
# which uploads it and flashes a lab board (shikra/lava/README.md). To only
# build the tarball without touching the lab, run flash-lava-package.
flash-lava: flash-lava-package
	$(CURDIR)/shikra/lava/submit.sh $(FLASH_LAVA_TARBALL) $(FLASH_LAVA_JOB)

flash-lava-package: $(BLOBS_STAMP)
	$(check-bootimage)
	$(check-uki)
	rm -rf $(FLASH_LAVA_DIR)
	@mkdir -p $(FLASH_LAVA_DIR)
	$(call resolve-files,$(sort $(FLASH_BOOTIMAGE_FILES) $(FLASH_UKI_FILES)),$(FLASH_LAVA_DIR))
	$(call rawprogram0-select,$(FLASH_LAVA_DIR),rawprogram0-boot.xml,$(FLASH_BOOT_PARTS))
	$(call rawprogram0-select,$(FLASH_LAVA_DIR),rawprogram0-only-kernel.xml,efi)
	@rm -f "$(FLASH_LAVA_DIR)/rawprogram0.xml"
	cp $(addprefix $(CURDIR)/shikra/output/,xbl.elf uefi.elf efi.bin) $(FLASH_LAVA_DIR)/
	tar -czf $(FLASH_LAVA_TARBALL) -C $(FLASH_LAVA_DIR) .
	@echo ""
	@echo "LAVA flash tarball assembled: $(FLASH_LAVA_TARBALL)"

flash-lava-yocto: flash-lava-yocto-package
	$(CURDIR)/shikra/lava/submit.sh $(FLASH_LAVA_YOCTO_TARBALL) $(FLASH_LAVA_YOCTO_JOB)

flash-lava-yocto-package:
	@if [ ! -f "$(YOCTO_FLASH)/$(FIREHOSE)" ]; then \
		echo "ERROR: Yocto flash image not found at $(YOCTO_FLASH)"; \
		echo "       Run 'make yocto' first to build the release image."; \
		exit 1; \
	fi
	tar -czf $(FLASH_LAVA_YOCTO_TARBALL) -C $(YOCTO_FLASH) .
	@echo "LAVA Yocto flash tarball assembled: $(FLASH_LAVA_YOCTO_TARBALL)"

################################################################################
# flash-lava-test: flash a lab board with this build and run the test plan
# shikra/lava/test-plan against it (qcom/lava/flash-lava-test.mk,
# qcom/lava/README.md). The job rebuilds the UKI with the test overlay on the
# LAVA worker and writes it into an ESP with 512-byte sectors, as 'uki' does.
################################################################################
LAVA_DEVICE_TYPE        = shikra-iqs-evk
LAVA_QDL_STORAGE        = emmc
LAVA_QDL_RAWPROGRAM     = rawprogram0-boot.xml rawprogram0-only-kernel.xml
LAVA_QDL_PATCH          = patch0.xml
LAVA_TEST_FLASH_TARGET  = flash-lava-package
LAVA_TEST_FLASH_TARBALL = $(FLASH_LAVA_TARBALL)
LAVA_TEST_UKI_IMAGE     = $(LINUX_IMAGE)
LAVA_TEST_UKI_DTB       = $(LINUX_DTB)
LAVA_TEST_UKI_INITRAMFS = $(BR_INITRAMFS)
LAVA_TEST_UKI_STUB      = $(UKI_STUB)
LAVA_TEST_UKI_BOOTAA64  =
LAVA_TEST_UKI_CMDLINE   = $(LINUX_CMDLINE)
LAVA_TEST_JOB_ARGS     += --firehose $(FIREHOSE) --efi-size $(EFI_BIN_SIZE) \
			  --efi-sector-size 512 --test-minutes 150 --job-minutes 210

include qcom/lava/flash-lava-test.mk
