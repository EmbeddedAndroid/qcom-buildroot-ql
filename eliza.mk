################################################################################
# eliza.mk: build system for the Qualcomm Eliza CQS EVK (Eliza)
#
# Produces two independent boot artifacts:
#
#   EFI path  (default):
#     eliza/output/efi.bin      FAT image containing uki.efi (UKI)
#
#   Boot-image path:
#     eliza/output/tz.mbn       TF-A BL2 with a QTI signature (sign-bl2, QTI
#                               remote signing); without access to it, a
#                               QTI-signed tz.mbn goes in eliza/input/
#     eliza/output/uefi.elf     FIP image (BL31 + OP-TEE + U-Boot)
#
# Boot sequence: XBL -> TF-A BL2 -> TF-A BL31 -> OP-TEE OS -> U-Boot -> Linux
# XBL loads BL2 from the tz partition into system IMEM (0x14693000, the
# stock TZ entry) and uefi.elf from the uefi partition to DDR at 0xa7000000,
# the stock UEFI load address. BL31 runs natively, without QTISECLIB. The EVK
# boots from eMMC; U-Boot loads the UKI from the ESP there. Linux runs at EL2,
# loads the QUPv3 firmware into its serial engines, which also sets up the QUP
# wrappers the ADSP shares, and starts the ADSP and CDSP through the OP-TEE PAS
# service.
#
# Main targets
# -----------------------------------------------------------------------------
#   all            Build OP-TEE OS, U-Boot, TF-A, Linux, Buildroot, and efi.bin
#   clean          Clean all components
#
#   uki            (Re)build the UKI FAT image from Linux + Buildroot initramfs
#   bootimage      Build uefi.elf (FIP) and tz.mbn (BL2 signed by sign-bl2)
#                  via optee-os, u-boot, tfa
#
#   optee-os       Build OP-TEE OS
#   u-boot         Build U-Boot
#   tfa            Build TF-A FIP + BL2, wrap the FIP into uefi.elf, then sign
#                  BL2 into tz.mbn when CASS_CAPABILITY is set
#   qtestsign-fetch  Clone qtestsign (auto-invoked by tfa)
#   sign-bl2       Sign the TF-A BL2 into tz.mbn (QTI remote signing)
#   linux          Build the kernel and the board DTB
#   linux-defconfig Configure the kernel (auto-invoked by linux if needed)
#   buildroot      Build the root filesystem (via common.mk)
#   verify-blobs   Verify the staged DSP and QUPv3 firmware and the FastRPC
#                  runtime against eliza/dsp-firmware.sha256 (a prereq of
#                  buildroot)
#
#   fetch-blobs    Download Eliza firmware blobs directly (no Yocto build)
#   yocto          Clone meta-qcom and build the OE eliza-evk-emmc BSP image via kas
#   flash-bootimage   Flash tz.mbn + uefi.elf via QDL (checks input/ -> yocto -> blobs)
#   flash-uki      Flash the updated efi.bin via QDL (checks input/ -> yocto -> blobs)
#   flash-yocto    Flash the complete unmodified Yocto release image via QDL
#   flash-lava     Package a combined loader + kernel tarball and flash a remote
#                  lab board via LAVA (the counterpart of flash-bootimage+flash-uki)
#   flash-lava-yocto  Package the COMPLETE Yocto release for LAVA (counterpart of
#                  flash-yocto; includes rootfs.img)
#   flash-lava-test   Flash a lab board via LAVA and run eliza/lava/test-plan
#   *-clean        Per-component clean targets
#
# Configurable variables (override on the command line or in the environment)
# -----------------------------------------------------------------------------
#   LINUX_DEFCONFIG       Kernel defconfig to apply (default: defconfig)
#   U-BOOT_CONFIG         U-Boot defconfig (default: qcom_defconfig)
#   U_BOOT_DEVICE_TREE    U-Boot device tree (default: qcom/eliza-cqs-evk)
#   TF_A_FLAGS            Flags passed to the TF-A make invocation
#   LINUX_CMDLINE         Kernel command line embedded in the UKI
#   EFI_BIN_SIZE          Size of the generated FAT32 image (default: 512M)
#   TZ_PROFILE, CASS_CAPABILITY, QTI_SIGN_SERVER_URL, QTI_SIGN_SERVER_PORT
#                         QTI remote signing (sign-bl2)
################################################################################

################################################################################
# Platform
################################################################################
PLATFORM            = eliza
OPTEE_OS_PLATFORM   = qcom-eliza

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

# QRTR userspace and the FastRPC daemon, started by the eliza/overlay init
# scripts: qrtr-ns registers the DSP protection domains, tqftpserv serves the
# DSP runtime from the apps rootfs, adsprpcd/cdsprpcd serve the FastRPC
# clients. Without them the DSP user PDs never come up.
BR2_PACKAGE_QRTR_EXT      = y
BR2_PACKAGE_TQFTPSERV_EXT = y
BR2_PACKAGE_FASTRPC_EXT   = y

# The test packages come from qcom/test.mk (TEST=y; the default is n), for
# the tests of eliza/lava/test-plan that it knows. Add a test here when the
# plan gains one.
QCOM_TESTS ?= boot-handoff remoteproc-smoke fastrpc cpufreq-policy \
	      gpu-render video-codec optee-xtest

# Device nodes through eudev, which usbutils (TEST=y) depends on.
BR2_ROOTFS_DEVICE_CREATION_DYNAMIC_EUDEV = y

# Root filesystem: compressed CPIO for use as initramfs
BR2_TARGET_GENERIC_ISSUE     = "OP-TEE embedded distrib for $(PLATFORM)"
BR2_TARGET_ROOTFS_CPIO       = y
BR2_TARGET_ROOTFS_CPIO_GZIP  = y

# TF-A, Linux, U-Boot and OP-TEE are built outside of Buildroot; the OP-TEE
# client, xtest and examples come from the br-ext packages.
BR2_LINUX_KERNEL              = n
# Overlay: the init scripts plus the firmware and DSP runtime staged by the
# linux-firmware and dsp-runtime targets (see below). No kernel modules:
# linux-defconfig sets CONFIG_MODULES=n.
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

# Mesa 25.2.8 from the GPU test patches has no Adreno 722 entry;
# eliza/buildroot-patches adds it on top of them.
QCOM_TEST_GPU_BR_PATCHES = $(sort $(wildcard $(CURDIR)/qcom/test/gpu/buildroot-patches/*.patch)) \
			   $(sort $(wildcard $(CURDIR)/eliza/buildroot-patches/*.patch))

include common.mk
include toolchain.mk
include qcom/test.mk

# The rest of eliza/lava/test-plan (the qcom-linux-testkit suites,
# wlan-smoke and alsa-smoke) needs ethtool, iperf3, iw and the regulatory
# database, lspci, lsusb -v, BlueZ with D-Bus (bluetoothctl, and hciconfig
# from the deprecated tools, which need TOOLS too), aplay and arecord, and
# coreutils and Python 3 beyond BusyBox. Buildroot offers coreutils only
# with BUSYBOX_SHOW_OTHERS.
ifeq ($(TEST),y)
BR2_PACKAGE_BUSYBOX_SHOW_OTHERS     ?= y
BR2_PACKAGE_ALSA_UTILS              ?= y
BR2_PACKAGE_ALSA_UTILS_APLAY        ?= y
BR2_PACKAGE_ETHTOOL                 ?= y
BR2_PACKAGE_IPERF3                  ?= y
BR2_PACKAGE_IW                      ?= y
BR2_PACKAGE_WIRELESS_REGDB          ?= y
BR2_PACKAGE_PCIUTILS                ?= y
BR2_PACKAGE_DBUS                    ?= y
BR2_PACKAGE_BLUEZ5_UTILS            ?= y
BR2_PACKAGE_BLUEZ5_UTILS_CLIENT     ?= y
BR2_PACKAGE_BLUEZ5_UTILS_DEPRECATED ?= y
BR2_PACKAGE_BLUEZ5_UTILS_TOOLS      ?= y
BR2_PACKAGE_USBUTILS                ?= y
BR2_PACKAGE_COREUTILS               ?= y
BR2_PACKAGE_PYTHON3                 ?= y
endif

# common.mk passes CFG_IN_TREE_EARLY_TAS to OP-TEE on the make command line,
# which turns the platform target.mk's '+= qcom_pas/...' into a no-op. Append
# the qcom_pas PAS TA here (after the include) so it is embedded as an early TA
# and advertised on the TEE bus; qcom_pas_tee (Linux) needs it to bind the PAS
# remoteprocs.
CFG_IN_TREE_EARLY_TAS += qcom_pas/cff7d191-7ca0-4784-af13-48223b9a4fbe

# Buildroot rejects PATH entries containing spaces (Windows paths from WSL).
export PATH := $(shell echo "$$PATH" | tr ':' '\n' | grep -v ' ' | tr '\n' ':' | sed 's/:$$//')

################################################################################
# Top-level targets
################################################################################
.PHONY: all clean

all: optee-os u-boot tfa linux buildroot uki

clean: tfa-clean optee-os-clean u-boot-clean linux-clean buildroot-clean

.PHONY: help
help:
	@echo "Qualcomm Eliza CQS EVK (Eliza) build system"
	@echo ""
	@echo "Output targets  (write files to eliza/output/)"
	@echo "  make uki"
	@echo "    Intermediate: linux, buildroot"
	@echo "    Produces:     eliza/output/efi.bin  - FAT32 image with UKI (EFI boot path)"
	@echo ""
	@echo "  make bootimage"
	@echo "    Intermediate: optee-os, u-boot, tfa"
	@echo "    Produces:     eliza/output/uefi.elf - FIP image (BL31 + OP-TEE + U-Boot) at 0xa7000000"
	@echo "                  eliza/output/tz.mbn   - BL2 with a QTI signature (when CASS_CAPABILITY is set)"
	@echo ""
	@echo "Top-level targets"
	@echo "  all            Build OP-TEE OS, U-Boot, TF-A, Linux, Buildroot, efi.bin"
	@echo "  clean          Clean all components"
	@echo ""
	@echo "Component targets"
	@echo "  optee-os       Build OP-TEE OS"
	@echo "  u-boot         Build U-Boot (\$$(U-BOOT_CONFIG) + tfa-optee.config)"
	@echo "  tfa            Build TF-A FIP + BL2, wrap the FIP into uefi.elf, sign BL2 into tz.mbn"
	@echo "  qtestsign-fetch  Clone qtestsign (signs uefi.elf, auto-invoked by tfa)"
	@echo "  sign-bl2       Sign the TF-A BL2 into tz.mbn (QTI remote signing)"
	@echo "  linux          Build the kernel + the board DTB (runs linux-defconfig if .config is absent)"
	@echo "  linux-defconfig  Apply \$$(LINUX_DEFCONFIG) and the eliza config (TEE/OP-TEE/PAS/KVM, MODULES=n)"
	@echo "  buildroot      Build the root filesystem"
	@echo "  verify-blobs   Verify the staged firmware and DSP runtime (eliza/dsp-firmware.sha256)"
	@echo "  uki            Rebuild Buildroot rootfs + kernel, build UKI, write eliza/output/efi.bin"
	@echo ""
	@echo "Boot-image targets"
	@echo "  bootimage      Build uefi.elf (FIP) + tz.mbn (BL2 signed by sign-bl2)"
	@echo ""
	@echo "Flash targets"
	@echo "  flash-bootimage  Flash tz.mbn + uefi.elf via QDL (with the stock boot firmware of the eMMC)"
	@echo "                 Missing files are auto-copied from the Yocto flash directory if present,"
	@echo "                 otherwise run 'make fetch-blobs' or copy them manually to eliza/input/"
	@echo "  flash-uki      Flash efi.bin via QDL"
	@echo "                 Same fallback logic as flash-bootimage for missing input files"
	@echo "  flash-yocto    Flash the complete unmodified Yocto release via QDL"
	@echo "                 Programs every rawprogram*/patch* in the Yocto deploy dir"
	@echo "  flash-lava     Package loader + kernel into a flat tarball and flash a"
	@echo "                 remote lab board via LAVA instead of local USB QDL."
	@echo "                 Output: eliza/output/eliza-flash.qcomflash.tar.gz"
	@echo "                 (combines what flash-bootimage + flash-uki flash; no rootfs)"
	@echo "  flash-lava-yocto  Package the COMPLETE Yocto release (all partitions +"
	@echo "                 rootfs.img) for LAVA (eliza/output/eliza-yocto.qcomflash.tar.gz);"
	@echo "                 the LAVA counterpart of flash-yocto (needs 'make yocto')"
	@echo "  flash-lava-test  Flash a remote lab board via LAVA AND run the"
	@echo "                 suites of eliza/lava/test-plan against it; see"
	@echo "                 qcom/lava/README.md"
	@echo ""
	@echo "Firmware blob targets (alternative to 'make yocto')"
	@echo "  fetch-blobs    Download Eliza firmware blobs directly, no Yocto build needed"
	@echo "                 Sources: softwarecenter.qualcomm.com + qcom-ptool"
	@echo "                 Output: eliza/blobs/  (flash targets use this as a fallback)"
	@echo "                 Lookup order: eliza/input/ -> Yocto deploy dir -> eliza/blobs/"
	@echo "  fetch-blobs-clean  Remove eliza/blobs/"
	@echo ""
	@echo "Yocto targets"
	@echo "  yocto          Clone meta-qcom (if absent) and build the OE eliza-evk-emmc BSP image via kas"
	@echo "                 Output: yocto/build/tmp/deploy/images/eliza-evk-emmc/"
	@echo "  yocto-clean    Remove the cloned meta-qcom directory"
	@echo ""
	@echo "Clean targets"
	@echo "  optee-os-clean, u-boot-clean, tfa-clean, linux-clean,"
	@echo "  buildroot-clean, uki-clean, bootimage-clean, yocto-clean,"
	@echo "  linux-firmware-clean, dsp-runtime-clean"
	@echo ""
	@echo "Configurable variables (override on the command line or in the environment)"
	@echo "  LINUX_DEFCONFIG       Kernel defconfig                    (default: defconfig)"
	@echo "  U-BOOT_CONFIG         U-Boot defconfig                    (default: qcom_defconfig)"
	@echo "  U_BOOT_DEVICE_TREE    U-Boot device tree                  (default: qcom/eliza-cqs-evk)"
	@echo "  TF_A_FLAGS            Flags for TF-A make                 (default: PLAT=eliza_mtp SPD=opteed)"
	@echo "  LINUX_CMDLINE         Kernel command line in UKI          (default: root=/dev/ram0 rw console=ttyMSM0 ...)"
	@echo "  EFI_BIN_SIZE          Size of the FAT32 image             (default: 512M)"
	@echo "  SECTOOL               sectools with QTI-REMOTE signing    (default: sectools from PATH)"
	@echo "  TZ_PROFILE            TZ security profile for sign-bl2    (default: \$$(QTI_SIGN_DIR)/eliza_tz_security_profile.xml)"
	@echo "  CASS_CAPABILITY, QTI_SIGN_SERVER_URL, QTI_SIGN_SERVER_PORT  QTI remote signing"

################################################################################
# OP-TEE OS
################################################################################
.PHONY: optee-os optee-os-clean

optee-os: optee-os-common

optee-os-clean: optee-os-clean-common

################################################################################
# U-Boot
#
# Configures with $(U-BOOT_CONFIG) and board/qualcomm/tfa-optee.config
# (CONFIG_TEE/CONFIG_OPTEE). BL31 hands over no device
# tree, so U-Boot runs with the one it carries ($(U_BOOT_DEVICE_TREE)).
################################################################################
U-BOOT_EXPORTS       = CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"
U-BOOT_CONFIG       ?= qcom_defconfig
U-BOOT_FRAGMENTS    ?= tfa-optee.config
U_BOOT_DEVICE_TREE  ?= qcom/eliza-cqs-evk

.PHONY: u-boot u-boot-clean

u-boot:
	$(U-BOOT_EXPORTS) $(MAKE) -C $(U-BOOT_PATH) $(U-BOOT_CONFIG) $(U-BOOT_FRAGMENTS)
	$(U-BOOT_EXPORTS) $(MAKE) -C $(U-BOOT_PATH) -j$(shell nproc) \
		DEVICE_TREE=$(U_BOOT_DEVICE_TREE)

u-boot-clean:
	$(U-BOOT_EXPORTS) $(MAKE) -C $(U-BOOT_PATH) clean

################################################################################
# ARM Trusted Firmware
#
# Build order:  optee-os -> u-boot -> tfa (BL32=tee-raw.bin, BL33=u-boot.bin)
#
# Generates:
#   eliza/output/tz.mbn    BL2 built by TF-A and signed into tz.mbn by sign-bl2
#                          (QTI remote signing). Without CASS_CAPABILITY tfa
#                          leaves it out; the flash targets then take
#                          eliza/input/tz.mbn.
#   eliza/output/uefi.elf  FIP ELF (BL31 + OP-TEE OS + U-Boot) at 0xa7000000,
#                          with a qtestsign MBN v7 test signature. TF-A's
#                          tools/qti/generate_fip_elf.sh signs MBN v6 only,
#                          so the ELF is linked here with its linker script.
################################################################################
TF_A_EXPORTS  = CROSS_COMPILE="$(AARCH64_CROSS_COMPILE)"
TF_A_FLAGS   ?= PLAT=eliza_mtp SPD=opteed
FIP_LOAD_ADDR = 0xa7000000
# The uefi partition, in bytes.
UEFI_PART_SIZE = 5242880

BL32_BIN      = $(OPTEE_OS_PATH)/out/arm/core/tee-raw.bin
BL33_BIN      = $(U-BOOT_PATH)/u-boot.bin
BL2_ELF       = $(TF_A_PATH)/build/eliza_mtp/release/bl2/bl2.elf
FIP_BIN       = $(TF_A_PATH)/build/eliza_mtp/release/fip.bin

# sectools with QTI remote signing (QTI-REMOTE) comes with the Qualcomm
# signing package; the public Software Center release lacks that mode.
SECTOOL      ?= sectools

# XBL authenticates the TZ image with the QTI authenticator even with secure
# boot disabled, so BL2 needs a QTI signature. Eliza takes MBN v7
# images: an ECDSA P-384 QTI signature bound to the SoC hardware version.
# The security profile, the capability and the signing server
# come with a Qualcomm signing account; none of them is needed to build.
QTI_SIGN_DIR         ?=
TZ_PROFILE           ?= $(QTI_SIGN_DIR)/eliza_tz_security_profile.xml
CASS_CAPABILITY      ?=
QTI_SIGN_SERVER_URL  ?=
QTI_SIGN_SERVER_PORT ?=
QTI_SIGN_FLAGS        = --platform-binding SOC-HW-VER

.PHONY: tfa tfa-clean sign-bl2 qtestsign-fetch

# sign-bl2: sign the freshly built BL2 into tz.mbn through the QTI remote
# signing service (CASS), then validate it.
sign-bl2:
	@[ -n "$(CASS_CAPABILITY)" ] || { echo "sign-bl2: set CASS_CAPABILITY"; exit 1; }
	@[ -n "$(QTI_SIGN_SERVER_URL)" ] || { echo "sign-bl2: set QTI_SIGN_SERVER_URL"; exit 1; }
	@[ -n "$(QTI_SIGN_SERVER_PORT)" ] || { echo "sign-bl2: set QTI_SIGN_SERVER_PORT"; exit 1; }
	@test -f "$(TZ_PROFILE)" || { echo "sign-bl2: $(TZ_PROFILE) not found: set QTI_SIGN_DIR or TZ_PROFILE"; exit 1; }
	@test -f $(BL2_ELF) || { echo "sign-bl2: $(BL2_ELF) not found: run 'make tfa' first"; exit 1; }
	@mkdir -p $(CURDIR)/eliza/output
	$(SECTOOL) secure-image $(BL2_ELF) \
		--outfile $(CURDIR)/eliza/output/tz.mbn.tmp \
		--image-id TZ \
		--security-profile $(TZ_PROFILE) \
		--qti --sign --signing-mode QTI-REMOTE $(QTI_SIGN_FLAGS) \
		--cass-capability $(CASS_CAPABILITY) \
		--qti-remote-signing-server-url $(QTI_SIGN_SERVER_URL) \
		--qti-remote-signing-server-port $(QTI_SIGN_SERVER_PORT)
	$(SECTOOL) secure-image $(CURDIR)/eliza/output/tz.mbn.tmp --validate --qti \
		--image-id TZ --security-profile $(TZ_PROFILE)
	mv $(CURDIR)/eliza/output/tz.mbn.tmp $(CURDIR)/eliza/output/tz.mbn
	@echo "Signed BL2 -> eliza/output/tz.mbn (QTI remote signing)"

# qtestsign: test-signs uefi.elf (MBN v7, image type uefi); no secrets.
QTESTSIGN_PATH ?= $(ROOT)/qtestsign
QTESTSIGN_REPO ?= https://github.com/msm8916-mainline/qtestsign
QTESTSIGN_REV  ?= 0eef3b552b1ada848f22bad38ab2e40407307c5b
FIP_WORK        = $(CURDIR)/eliza/output/.fip

qtestsign-fetch:
	git init -q $(QTESTSIGN_PATH)
	git -C $(QTESTSIGN_PATH) cat-file -e $(QTESTSIGN_REV) 2>/dev/null || \
		git -C $(QTESTSIGN_PATH) fetch -q $(QTESTSIGN_REPO) $(QTESTSIGN_REV)
	git -C $(QTESTSIGN_PATH) checkout -q $(QTESTSIGN_REV)

tfa: optee-os u-boot qtestsign-fetch
	$(TF_A_EXPORTS) $(MAKE) -C $(TF_A_PATH) -j$(shell nproc) $(TF_A_FLAGS) \
		BL32=$(BL32_BIN) \
		BL33=$(BL33_BIN) \
		fip all
	@mkdir -p $(CURDIR)/eliza/output
	@# A tz.mbn signed from an earlier BL2 no longer matches this build.
	rm -f $(CURDIR)/eliza/output/tz.mbn
	@if [ -n "$(CASS_CAPABILITY)" ]; then \
		$(MAKE) --no-print-directory sign-bl2; \
	else \
		echo "NOTE: CASS_CAPABILITY is not set, so BL2 is not signed: run 'make sign-bl2'"; \
		echo "      or place a QTI-signed tz.mbn in eliza/input/"; \
	fi
	rm -rf $(FIP_WORK) && mkdir -p $(FIP_WORK)
	$(AARCH64_CROSS_COMPILE)objcopy -I binary -B aarch64 -O elf64-littleaarch64 \
		$(FIP_BIN) $(FIP_WORK)/fip.o
	$(AARCH64_CROSS_COMPILE)ld $(FIP_WORK)/fip.o -o $(FIP_WORK)/fip_unsigned.elf -EL \
		-T $(TF_A_PATH)/tools/qti/fip-elf.lds \
		--defsym=ELFENTRY=$(FIP_LOAD_ADDR) -Ttext=$(FIP_LOAD_ADDR)
	python3 $(QTESTSIGN_PATH)/qtestsign.py -v7 uefi \
		-o $(CURDIR)/eliza/output/uefi.elf $(FIP_WORK)/fip_unsigned.elf
	rm -rf $(FIP_WORK)
	@[ $$(stat -c %s $(CURDIR)/eliza/output/uefi.elf) -le $(UEFI_PART_SIZE) ] || \
		{ echo "ERROR: uefi.elf does not fit in the uefi partition"; exit 1; }

tfa-clean:
	$(TF_A_EXPORTS) $(MAKE) -C $(TF_A_PATH) $(TF_A_FLAGS) clean

################################################################################
# Linux kernel
#
# linux-defconfig applies $(LINUX_DEFCONFIG) and the options below; linux runs
# it when there is no .config. All drivers on the boot / OP-TEE / DSP path
# must be built in: the rootfs is a RAM initramfs embedded in the UKI with no
# module autoloading, so linux-defconfig disables CONFIG_MODULES and linux
# fails if one of LINUX_ON_CONFIGS is not built in.
#
# LINUX_ON_CONFIGS: PAS remoteprocs with the OP-TEE backend, GLINK over SMEM,
# QRTR and FastRPC, the DMA-BUF heaps FastRPC clients allocate from, and what
# arm64 defconfig builds as modules or leaves out for Eliza: the GCC, TCSR
# clock and TLMM drivers, the interconnect provider and the APSS watchdog,
# which XBL leaves running and Linux services at EL2 (WATCHDOG_SYSFS for
# its identity in sysfs, which the watchdog test reads). Then the rest of the
# board: the Adreno GPU (eliza-el2.dtbo disables the zap shader at EL2), the
# QCC2072 Wi-Fi on PCIe0 and its Bluetooth on uart5 (M.2 power sequencing),
# the sound card (WSA884x speakers over SoundWire, the LPASS macros, the
# LPASS LPI pin controller Eliza shares with Milos) and the iris video
# codec. PCIe hotplug for s2idle: without it the hotplug-capable PCIe0 root
# port stays out of D3, genpd turns its GDSC off under the live controller
# and the GDSC does not come back on resume. This kernel's Eliza iris data
# describes a vpu33 core and loads vpu33_p2_s7.mbn, staged from
# linux-firmware below. The Bluetooth probes but does not come up: hci_qca
# does not know the QCC2072 yet.
# LINUX_OFF_CONFIGS: linux fails if one of them is set.
#   ARM_SMCCC_SOC_ID: the SMCCC SoC ID device registers before the Qualcomm
#   socinfo device and takes soc0, whose soc_id then reads jep106:0070:<id>;
#   the Qualcomm AI Runtime reads soc0's soc_id as a number and aborts.
#
# Generates:
#   linux/arch/arm64/boot/vmlinuz.efi
#   linux/arch/arm64/boot/dts/qcom/eliza-cqs-evk-el2.dtb
#
# The kernel tree has no EL2 composite for the CQS EVK (only eliza-mtp-el2), so
# linux builds eliza-cqs-evk.dtb with symbols and applies eliza-el2.dtbo to it
# with fdtoverlay, as the kernel does for its -el2 composites. It also applies
# eliza/dts/eliza-cqs-evk-qupv3fw.dtso: the EVK DT, unlike the MTP DT, does
# not name the QUPv3 firmware, and without it the geni I2C probe fails and the
# ADSP takes a QUP fatal error as soon as it starts. And
# eliza/dts/eliza-el2-iris.dtso: eliza-el2.dtbo leaves out the stream of the
# iris firmware fetches, which the SMMU then blocks.
################################################################################
LINUX_EXPORTS     = ARCH=arm64 CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"
LINUX_DEFCONFIG  ?= defconfig
LINUX_ON_CONFIGS  = \
	REMOTEPROC QCOM_Q6V5_PAS QCOM_SYSMON QCOM_PAS QCOM_PAS_TEE QCOM_SCM \
	RPMSG RPMSG_QCOM_GLINK RPMSG_QCOM_GLINK_SMEM QCOM_SMEM QCOM_SMP2P \
	QCOM_APCS_IPC QCOM_AOSS_QMP QCOM_RPMHPD QRTR QRTR_SMD QCOM_PD_MAPPER \
	QCOM_FASTRPC CMA DMA_CMA DMABUF_HEAPS DMABUF_HEAPS_SYSTEM DMABUF_HEAPS_CMA \
	QCOM_SOCINFO MEMTEST CLK_ELIZA_GCC CLK_ELIZA_TCSRCC PINCTRL_ELIZA \
	INTERCONNECT_QCOM_ELIZA QCOM_WDT WATCHDOG_SYSFS DRM_MSM CLK_ELIZA_GPUCC \
	VIDEO_QCOM_IRIS CLK_ELIZA_VIDEOCC ATH12K BT_HCIUART_QCA \
	POWER_SEQUENCING_PCIE_M2 HOTPLUG_PCI_PCIE SND_SOC_SC8280XP SOUNDWIRE_QCOM \
	SND_SOC_WSA884X SND_SOC_LPASS_VA_MACRO SND_SOC_LPASS_WSA_MACRO \
	PINCTRL_MILOS_LPASS_LPI
LINUX_OFF_CONFIGS = ARM_SMCCC_SOC_ID
# The FastRPC runtime is picked by the DT model (see dsp-runtime).
LINUX_DT_MODEL    = Qualcomm Technologies, Inc. Eliza CQS EVK
LINUX_DT_BASE     = eliza-cqs-evk
LINUX_DTS_DIR     = $(LINUX_PATH)/arch/arm64/boot/dts/qcom
LINUX_BOARD_DTBOS = $(addprefix $(LINUX_DTS_DIR)/,eliza-cqs-evk-qupv3fw.dtbo eliza-el2-iris.dtbo)

.PHONY: linux-defconfig linux linux-clean

linux-defconfig:
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) mrproper
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) $(LINUX_DEFCONFIG)
	$(LINUX_EXPORTS) $(LINUX_PATH)/scripts/config --file $(LINUX_PATH)/.config \
		-e TEE \
		-e OPTEE \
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
		DTC_FLAGS_$(LINUX_DT_BASE)=-@ \
		Image vmlinuz.efi qcom/$(LINUX_DT_BASE).dtb qcom/eliza-el2.dtbo
	for o in $(LINUX_BOARD_DTBOS); do \
		$(LINUX_PATH)/scripts/dtc/dtc -q -@ -I dts -O dtb -o $$o \
			$(CURDIR)/eliza/dts/$$(basename $$o .dtbo).dtso || exit 1; \
	done
	$(LINUX_PATH)/scripts/dtc/fdtoverlay -o $(LINUX_DTB) \
		-i $(LINUX_DTS_DIR)/$(LINUX_DT_BASE).dtb $(LINUX_DTS_DIR)/eliza-el2.dtbo \
		$(LINUX_BOARD_DTBOS)
	$(LINUX_PATH)/scripts/dtc/dtc -q -I dtb -O dts $(LINUX_DTB) | \
		grep -qF 'model = "$(LINUX_DT_MODEL)";'

linux-clean:
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) clean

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
#   eliza/output/efi.bin  FAT32 image (512 MiB)
################################################################################
LINUX_IMAGE   = $(LINUX_PATH)/arch/arm64/boot/vmlinuz.efi
LINUX_DTB     = $(LINUX_DTS_DIR)/$(LINUX_DT_BASE)-el2.dtb
BR_INITRAMFS  = $(ROOT)/out-br/images/rootfs.cpio.gz
UKI_STUB      = $(CURDIR)/eliza/ukify/linuxaa64.efi.stub
EFI_BIN_SIZE  = 512M
EFI_SECTOR_SIZE = 512

# The EVK DT has no display subsystem, so the GPU only binds as its own
# DRM device.
LINUX_CMDLINE ?= \
	root=/dev/ram0 rw \
	console=ttyMSM0,115200 \
	earlycon \
	msm.separate_gpu_kms=1

.PHONY: uki uki-clean

uki: linux buildroot
	@mkdir -p $(CURDIR)/eliza/output
	rm -f $(LINUX_PATH)/uki.efi $(CURDIR)/eliza/output/efi.bin
	ukify build \
		--linux=$(LINUX_IMAGE) \
		--initrd=$(BR_INITRAMFS) \
		--cmdline='$(strip $(LINUX_CMDLINE))' \
		--efi-arch=aa64 \
		--stub=$(UKI_STUB) \
		--os-release=@/etc/os-release \
		--devicetree=$(LINUX_DTB) \
		--output=$(LINUX_PATH)/uki.efi
	truncate -s $(EFI_BIN_SIZE) $(CURDIR)/eliza/output/efi.bin
	mkfs.fat -F 32 -S $(EFI_SECTOR_SIZE) $(CURDIR)/eliza/output/efi.bin
	mmd -i $(CURDIR)/eliza/output/efi.bin ::/EFI
	mmd -i $(CURDIR)/eliza/output/efi.bin ::/EFI/BOOT
	mmd -i $(CURDIR)/eliza/output/efi.bin ::/EFI/Linux
	mcopy -i $(CURDIR)/eliza/output/efi.bin $(LINUX_PATH)/uki.efi ::/EFI/Linux/uki.efi
	mcopy -i $(CURDIR)/eliza/output/efi.bin $(LINUX_PATH)/uki.efi ::/EFI/BOOT/bootaa64.efi

uki-clean:
	rm -f $(LINUX_PATH)/uki.efi $(CURDIR)/eliza/output/efi.bin

################################################################################
# Loader image (tz.mbn + uefi.elf)
#
# Builds the FIP (uefi.elf) via optee-os -> u-boot -> tfa. The tfa target
# builds the BL2 and, with CASS_CAPABILITY set, signs it into tz.mbn.
################################################################################
.PHONY: bootimage bootimage-clean

bootimage: optee-os u-boot tfa

bootimage-clean: tfa-clean optee-os-clean u-boot-clean
	rm -f eliza/output/tz.mbn eliza/output/uefi.elf

################################################################################
# Flash helpers
#
# Both targets resolve their input files eliza/input/ -> Yocto deploy ->
# eliza/blobs/ ('make fetch-blobs'), copy them next to the build outputs in
# eliza/output/ and run qdl there with the board in EDL. The CQS EVK boots
# from eMMC: the whole boot chain, the ESP and the rootfs are in the user
# data area (physical partition 0, rawprogram0.xml); boot partition 1
# (rawprogram1.xml) holds only the CDT, which is not written.
#
#   flash-bootimage   Flashes the GPT and the partitions of the user data
#                  area that have an image, except efi, rootfs and dtb
#                  (rawprogram0-bootimage.xml, generated from rawprogram0.xml):
#                  the stock boot firmware with the built tz.mbn + uefi.elf
#                  in the tz and uefi partitions of both slots. Requires
#                  eliza/output/uefi.elf ('make bootimage') and a tz.mbn,
#                  from eliza/output/ (sign-bl2) or else eliza/input/.
#
#   flash-uki      Flashes only the EFI partition (efi.bin / UKI) via QDL.
#                  Requires eliza/output/efi.bin; run 'make uki' first.
#                  Kernel-only update, without reflashing the loader.
#                  rawprogram0-only-kernel.xml is generated from
#                  rawprogram0.xml by keeping only the efi partition entry.
#
#   flash-lava     Packages the loader + kernel sets into a single flat tarball
#                  (eliza/output/eliza-flash.qcomflash.tar.gz) and flashes a
#                  REMOTE lab board via LAVA, the counterpart of running
#                  flash-bootimage + flash-uki together over USB. See eliza/lava/.
#   flash-lava-yocto  The LAVA counterpart of flash-yocto: packages the complete
#                  Yocto release (incl. rootfs.img) as a flat tarball
#                  (eliza/output/eliza-yocto.qcomflash.tar.gz) and flashes it
#                  to a remote lab board.
################################################################################
FIREHOSE = xbl_s_devprg_ns.melf
TZ_MBN   = $(firstword $(wildcard $(CURDIR)/eliza/output/tz.mbn $(CURDIR)/eliza/input/tz.mbn))
QDL_FLAGS = --storage emmc

# What rawprogram0-bootimage.xml writes besides the built tz.mbn and
# uefi.elf: the stock boot firmware, the apdp partitions (zeros) and the
# partition table, and the patches that fix up that table on the device.
FLASH_BOOTIMAGE_FILES = \
	$(FIREHOSE) rawprogram0.xml patch0.xml gpt_main0.bin gpt_backup0.bin \
	aop.mbn aop_devcfg.mbn cpucp.elf cpucp_dtbs.elf dcd.mbn devcfg_rfcomm.mbn \
	hypvm.mbn imagefv.elf multi_image_qti.mbn sdi.mbn shrm.elf uefi_dtbs.elf \
	uefi_sec.mbn XblRamdump.elf xbl_config.elf xbl_s.melf zeros_33sectors.bin

FLASH_UKI_FILES = \
	$(FIREHOSE) rawprogram0.xml gpt_main0.bin gpt_backup0.bin patch0.xml

# resolve-files <files> <destination>: copy each file from eliza/input/, the
# Yocto flash directory or eliza/blobs/, in that order.
define resolve-files
	@for f in $(1); do \
		if [ -f "$(CURDIR)/eliza/input/$$f" ]; then \
			cp "$(CURDIR)/eliza/input/$$f" "$(2)/$$f"; \
		elif [ -f "$(YOCTO_FLASH)/$$f" ]; then \
			echo "Copying $$f from Yocto flash directory..."; \
			cp "$(YOCTO_FLASH)/$$f" "$(2)/$$f"; \
		elif [ -f "$(BLOBS_DIR)/$$f" ]; then \
			echo "Copying $$f from blobs directory..."; \
			cp "$(BLOBS_DIR)/$$f" "$(2)/$$f"; \
		else \
			echo "ERROR: $$f not found in eliza/input/, $(YOCTO_FLASH), or $(BLOBS_DIR)"; \
			echo "       Run 'make fetch-blobs' or 'make yocto', or copy it manually to eliza/input/"; \
			exit 1; \
		fi; \
	done
endef

define check-bootimage
	@if [ ! -f "$(CURDIR)/eliza/output/uefi.elf" ]; then \
		echo "ERROR: eliza/output/uefi.elf not found"; \
		echo "       Run 'make bootimage' first to build the boot chain."; \
		exit 1; \
	fi
	@if [ -z "$(TZ_MBN)" ]; then \
		echo "ERROR: no tz.mbn in eliza/output/ or eliza/input/"; \
		echo "       Run 'make sign-bl2' or place a QTI-signed tz.mbn in eliza/input/."; \
		exit 1; \
	fi
endef

define check-uki
	@if [ ! -f "$(CURDIR)/eliza/output/efi.bin" ]; then \
		echo "ERROR: eliza/output/efi.bin not found"; \
		echo "       Run 'make uki' first to build the UKI image."; \
		exit 1; \
	fi
endef

# rawprogram0-bootimage <dir>: rawprogram0.xml without the efi, rootfs and
# dtb partitions. The DTB is embedded in uki.efi and rootfs.img is not built.
define rawprogram0-bootimage
	@echo "Generating rawprogram0-bootimage.xml (boot chain and partition table)..."
	@grep -v -e 'filename="efi\.bin"' -e 'filename="rootfs\.img"' -e 'filename="dtb\.bin"' \
		"$(1)/rawprogram0.xml" > "$(1)/rawprogram0-bootimage.xml"
endef

# rawprogram0-only-kernel <dir>: keep only the efi.bin entry of rawprogram0.xml.
define rawprogram0-only-kernel
	@echo "Generating rawprogram0-only-kernel.xml (efi partition only)..."
	@{ printf '<?xml version="1.0" ?>\n<data>\n'; \
	   grep 'filename="efi.bin"' "$(1)/rawprogram0.xml"; \
	   printf '</data>\n'; } > "$(1)/rawprogram0-only-kernel.xml"
endef

.PHONY: flash-bootimage flash-uki

flash-bootimage:
	$(check-bootimage)
	$(call resolve-files,$(FLASH_BOOTIMAGE_FILES),$(CURDIR)/eliza/output)
	@# A link, not a copy, so a later input/tz.mbn is not shadowed by this one.
	@[ "$(TZ_MBN)" = "$(CURDIR)/eliza/output/tz.mbn" ] || ln -sf $(TZ_MBN) $(CURDIR)/eliza/output/tz.mbn
	$(call rawprogram0-bootimage,$(CURDIR)/eliza/output)
	cd $(CURDIR)/eliza/output && \
		qdl --debug $(QDL_FLAGS) $(FIREHOSE) rawprogram0-bootimage.xml patch0.xml

flash-uki:
	$(check-uki)
	$(call resolve-files,$(FLASH_UKI_FILES),$(CURDIR)/eliza/output)
	$(call rawprogram0-only-kernel,$(CURDIR)/eliza/output)
	cd $(CURDIR)/eliza/output && \
		qdl --debug $(QDL_FLAGS) $(FIREHOSE) rawprogram0-only-kernel.xml patch0.xml

################################################################################
# fetch-blobs: Download Eliza firmware blobs directly (no Yocto build)
#
# Replicates what 'make yocto' downloads for the flash targets, without
# running the full OE build. All artifacts are publicly accessible; no
# Qualcomm account required. The flash targets leave eMMC boot partition 1
# (the CDT) alone, so the board keeps the CDT it has and none is fetched.
#
# Sources:
#   softwarecenter.qualcomm.com  boot binaries zip (XBL, AOP, firehose, ...)
#   github.com/qualcomm-linux/qcom-ptool  GPT tables + rawprogram XMLs
#     (generated from platforms/eliza-evk/emmc/partitions.conf)
#
# Output: eliza/blobs/, a flat directory with the same file names as
# YOCTO_FLASH. The flash targets check this directory as a fallback when a
# file is absent from eliza/input/ and the Yocto deploy directory.
################################################################################
BLOBS_VERSION  = 00017
BLOBS_DIR      = $(CURDIR)/eliza/blobs
BLOBS_STAMP    = $(BLOBS_DIR)/.fetch-complete-$(BLOBS_VERSION)-$(PTOOL_REVISION)

BOOTBIN_BASE   = https://softwarecenter.qualcomm.com/nexus/generic/product/chip/tech-package/CQ7790_bootbinaries.1.0/cq7790_bootbinaries.1.0-test-device-public/$(BLOBS_VERSION)
BOOTBIN_ZIP    = eliza_bootbinaries_$(BLOBS_VERSION).zip
BOOTBIN_URL    = $(BOOTBIN_BASE)/$(BOOTBIN_ZIP)
BOOTBIN_SHA256 = 373aec7a6c389a9921166ae84fafe49232db4199e6a161e4ba00ac61f0d26133

PTOOL_REPO     = https://github.com/qualcomm-linux/qcom-ptool.git
# Pinned: qcom-ptool has no release tags and its platform-source format
# drifts on the default branch. Bump this deliberately (and re-test).
PTOOL_REVISION = 5da6896fdfa1a7cb142e53145c543021d69fd9c9
PTOOL_DIR      = $(BLOBS_DIR)/qcom-ptool
PTOOL_PLATFORM = eliza-evk

.PHONY: fetch-blobs fetch-blobs-clean

fetch-blobs: $(BLOBS_STAMP) dsp-runtime

$(BLOBS_STAMP):
	@mkdir -p $(BLOBS_DIR)
	@# Boot binaries: firmware ELFs/MBNs/FVs, without the gpt/zeros images
	@# (from ptool) and uefi.elf/tz.mbn (replaced by our own build artifacts).
	@if ! echo "$(BOOTBIN_SHA256)  $(BLOBS_DIR)/$(BOOTBIN_ZIP)" | sha256sum --quiet -c 2>/dev/null; then \
		echo "Downloading Eliza boot binaries..."; \
		curl --retry 5 -s -S -L $(BOOTBIN_URL) -o $(BLOBS_DIR)/$(BOOTBIN_ZIP) || \
			{ rm -f $(BLOBS_DIR)/$(BOOTBIN_ZIP); exit 1; }; \
	fi
	@echo "$(BOOTBIN_SHA256)  $(BLOBS_DIR)/$(BOOTBIN_ZIP)" | sha256sum -c
	@rm -rf $(BLOBS_DIR)/bootbinaries
	@unzip -q -o $(BLOBS_DIR)/$(BOOTBIN_ZIP) -d $(BLOBS_DIR)/bootbinaries
	@find $(BLOBS_DIR)/bootbinaries -maxdepth 2 \
		\( -name '*.elf' -o -name '*.mbn' -o -name '*.fv' -o -name '*.bin' \
		   -o -name '*.melf' \) \
		! -name 'gpt_*.bin' ! -name 'zeros_*.bin' \
		! -name 'uefi.elf'  ! -name 'tz.mbn' \
		-exec cp -f {} $(BLOBS_DIR)/ \;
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
	@PTOOL=$(PTOOL_DIR)/.venv/bin/qcom-ptool; \
	PLAT_DIR=$(PTOOL_DIR)/platforms/$(PTOOL_PLATFORM)/emmc; \
	$$PTOOL gen_partition -i "$$PLAT_DIR/partitions.conf" -o "$$PLAT_DIR/partitions.xml" && \
	(cd "$$PLAT_DIR" && $$PTOOL ptool -x partitions.xml) && \
	find "$$PLAT_DIR" \
		\( -name 'gpt_*.bin' -o -name 'rawprogram*.xml' \
		   -o -name 'patch*.xml' -o -name 'zeros_*.bin' \) \
		-exec cp -f {} $(BLOBS_DIR)/ \;
	@# dtb.bin is a Yocto-built FAT image of kernel DTBs. It is not publicly
	@# available and not needed for UKI-based boot (the DTB is in uki.efi);
	@# removing its entries keeps qdl from failing on a missing file.
	@sed -i '/filename="dtb\.bin"/d' $(BLOBS_DIR)/rawprogram0.xml
	@touch $(BLOBS_STAMP)
	@echo "Blobs ready in $(BLOBS_DIR)/"

fetch-blobs-clean:
	rm -rf $(BLOBS_DIR)

################################################################################
# DSP firmware and the FastRPC runtime, staged into the buildroot overlay
# (eliza/overlay/):
#
#   linux-firmware  /lib/firmware/qcom/eliza/  the ADSP and CDSP images the
#                   remoteproc firmware-name properties of the board DT name
#                   and their protection-domain lists, and the QUPv3 serial
#                   engine firmware: with TF-A in place of the Qualcomm TZ,
#                   Linux loads it into its serial engines, which also sets
#                   up the QUP wrappers the ADSP shares, and the sound
#                   card's AudioReach topology; /lib/firmware/qcom/ the
#                   Adreno SQE and GMU firmware (no zap shader at EL2) and
#                   the iris firmware; /lib/firmware/ath12k/ and qca/ the
#                   QCC2072 Wi-Fi and Bluetooth firmware; /lib/firmware/ the
#                   licences they are distributed under.
#   dsp-runtime     /usr/share/qcom/  the FastRPC DSP runtime (fastrpc_shell_N,
#                   skels) from linux-msm/dsp-binaries and a conf.d yaml that
#                   maps the CQS EVK DT model to it. dsp-binaries has the
#                   runtime only under the Eliza MTP, which runs the same DSP
#                   images, so the MTP yaml is installed with the EVK model.
#                   It replaces the EVK yaml dsp-binaries ships, whose model
#                   key has a stray space and which names a directory the
#                   tag does not have.
#
# A DSP only loads a fastrpc_shell or skel whose segment hashes its signed
# image carries, so the runtime is the dsp-binaries runtime of the DSP builds
# in FW_SRCREV (DSP_BUILDS): LPAIDSP.HT.1.2.c2-00064-PAKALA-3 and
# CDSP.HT.3.1-00889-PAKALA-1. verify-blobs checks the pairs
# (qcom/scripts/dsp-runtime-check.py) and every staged file against
# eliza/dsp-firmware.sha256.
################################################################################
OVERLAY_DIR    = $(CURDIR)/eliza/overlay
# GitLab serves partial clones; git.kernel.org sends the whole tree.
FW_REPO       ?= https://gitlab.com/kernel-firmware/linux-firmware.git
FW_SRCREV     ?= 703a4d95f86606b14b8433e7197663874ef89eed
FW_SOC         = qcom/eliza
FW_SOC_FILES   = adsp.mbn adsp_dtb.mbn adspr.jsn adsps.jsn adspua.jsn \
		 cdsp.mbn cdsp_dtb.mbn cdspr.jsn eliza-cqs-evk-tplg.bin qupv3fw.elf
FW_EXTRA_FILES = qcom/gen71700_sqe.fw qcom/gen71700_gmu.bin \
		 qcom/vpu/vpu33_p2_s7.mbn \
		 ath12k/QCC2072/hw1.0/board-2.bin ath12k/QCC2072/hw1.0/firmware-2.bin \
		 qca/ornbtfw11.tlv qca/ornnv11.bin qca/ornbcscal11.bin
FW_LICENSES    = LICENSE.qcom LICENSE.qcom-2 NOTICE.qcom \
		 LICENSE.QualcommAtheros_ath10k NOTICE.qca LICENCE.linaro
FW_CLONE_DIR   = $(BLOBS_DIR)/linux-firmware
DSP_REPO      ?= https://github.com/linux-msm/dsp-binaries.git
DSP_TAG       ?= 20261019
DSP_CLONE_DIR  = $(BLOBS_DIR)/dsp-binaries
DSP_BOARD      = eliza/Qualcomm/Eliza-MTP
DSP_BUILDS     = adsp:LPAIDSP.HT.1.2.c2-00064-PAKALA-3 cdsp:CDSP.HT.3.1-00889-PAKALA-1
DSP_CONF       = hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml
DSP_CONF_MODEL = Qualcomm Technologies, Inc. Eliza MTP
DSP_EVK_CONF   = hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml
DSP_PAIRS      = adsp.mbn:adsp cdsp.mbn:cdsp
DSP_SHARE_DIR  = $(OVERLAY_DIR)/usr/share/qcom
FW_SHA256      = $(CURDIR)/eliza/dsp-firmware.sha256

.PHONY: linux-firmware linux-firmware-clean dsp-runtime dsp-runtime-clean verify-blobs

# Ensure the overlay directory exists so the buildroot rootfs assembly never
# fails on a missing BR2_ROOTFS_OVERLAY entry.
$(OVERLAY_DIR):
	@mkdir -p $(OVERLAY_DIR)

buildroot: verify-blobs | $(OVERLAY_DIR)

linux-firmware: | $(OVERLAY_DIR)
	@mkdir -p $(BLOBS_DIR)
	git -C $(FW_CLONE_DIR) cat-file -e $(FW_SRCREV) 2>/dev/null || { \
		rm -rf $(FW_CLONE_DIR) && \
		git init -q $(FW_CLONE_DIR) && \
		git -C $(FW_CLONE_DIR) fetch -q --depth=1 --filter=blob:none $(FW_REPO) $(FW_SRCREV); }
	@# Set on every run, so a clone made for an earlier file list gets the new files.
	git -C $(FW_CLONE_DIR) sparse-checkout set --no-cone \
		$(addprefix /LICENSES/,$(FW_LICENSES)) \
		$(addprefix /$(FW_SOC)/,$(FW_SOC_FILES)) $(addprefix /,$(FW_EXTRA_FILES))
	git -C $(FW_CLONE_DIR) checkout -q $(FW_SRCREV)
	rm -rf $(OVERLAY_DIR)/lib
	mkdir -p $(OVERLAY_DIR)/lib/firmware/$(FW_SOC)
	cp $(addprefix $(FW_CLONE_DIR)/LICENSES/,$(FW_LICENSES)) \
		$(OVERLAY_DIR)/lib/firmware/
	cd $(FW_CLONE_DIR)/$(FW_SOC) && cp $(FW_SOC_FILES) $(OVERLAY_DIR)/lib/firmware/$(FW_SOC)/
	for f in $(FW_EXTRA_FILES); do \
		mkdir -p $(OVERLAY_DIR)/lib/firmware/$$(dirname $$f) && \
		cp $(FW_CLONE_DIR)/$$f $(OVERLAY_DIR)/lib/firmware/$$f || exit 1; \
	done
	@echo "linux-firmware staged in $(OVERLAY_DIR)/lib/firmware/ (pinned $(FW_SRCREV))"

linux-firmware-clean:
	rm -rf $(FW_CLONE_DIR) $(OVERLAY_DIR)/lib

dsp-runtime: | $(OVERLAY_DIR)
	@mkdir -p $(BLOBS_DIR)
	[ "$$(git -C $(DSP_CLONE_DIR) describe --tags --exact-match 2>/dev/null)" = $(DSP_TAG) ] || { \
		rm -rf $(DSP_CLONE_DIR) && \
		git clone -q --depth=1 --filter=blob:none --no-checkout --branch $(DSP_TAG) \
			$(DSP_REPO) $(DSP_CLONE_DIR); }
	git -C $(DSP_CLONE_DIR) sparse-checkout set conf.d scripts \
		$(foreach b,$(DSP_BUILDS),$(DSP_BOARD)/$(lastword $(subst :, ,$(b))))
	git -C $(DSP_CLONE_DIR) checkout -q
	rm -rf $(OVERLAY_DIR)/usr
	mkdir -p $(DSP_SHARE_DIR)/conf.d
	for b in $(DSP_BUILDS); do \
		printf 'Install: %s\t%s\t%s\n' $(DSP_BOARD) $${b%%:*} $${b#*:}; \
	done > $(BLOBS_DIR)/dsp-config.txt
	cd $(DSP_CLONE_DIR) && ./scripts/install.sh $(BLOBS_DIR)/dsp-config.txt $(DSP_SHARE_DIR)
	grep -qxF '  $(DSP_CONF_MODEL):' $(DSP_CLONE_DIR)/conf.d/$(DSP_CONF)
	sed 's|^  $(DSP_CONF_MODEL):$$|  $(LINUX_DT_MODEL):|' $(DSP_CLONE_DIR)/conf.d/$(DSP_CONF) > \
		$(DSP_SHARE_DIR)/conf.d/$(DSP_EVK_CONF)
	grep -qxF '  $(LINUX_DT_MODEL):' $(DSP_SHARE_DIR)/conf.d/$(DSP_EVK_CONF)
	grep -qx '    DSP_LIBRARY_PATH: $(DSP_BOARD)/dsp' $(DSP_SHARE_DIR)/conf.d/$(DSP_EVK_CONF)
	@echo "DSP runtime staged in $(DSP_SHARE_DIR)/ (board: $(DSP_BOARD))"

dsp-runtime-clean:
	rm -rf $(DSP_CLONE_DIR) $(OVERLAY_DIR)/usr

verify-blobs: linux-firmware dsp-runtime
	python3 $(CURDIR)/qcom/scripts/dsp-runtime-check.py $(DSP_CLONE_DIR) \
		$(foreach p,$(DSP_PAIRS),$(OVERLAY_DIR)/lib/firmware/$(FW_SOC)/$(word 1,$(subst :, ,$(p))):$(DSP_SHARE_DIR)/$(DSP_BOARD)/dsp/$(word 2,$(subst :, ,$(p))))
	cd $(OVERLAY_DIR) && sha256sum --quiet -c $(FW_SHA256)
	@[ $$(cd $(OVERLAY_DIR) && find lib usr -type f | wc -l) -eq $$(wc -l < $(FW_SHA256)) ] || \
		{ echo "ERROR: $(OVERLAY_DIR) and $(FW_SHA256) list different files"; exit 1; }

################################################################################
# Yocto / kas: OE BSP image for the eliza-evk-emmc machine
#
# Clones meta-qcom (if not already present) and builds the Qualcomm BSP image
# via kas (meta-qcom BSP + OE no-distro build).
#
# Generates:
#   yocto/build/tmp/deploy/images/eliza-evk-emmc/
#
# The deploy directory contains all files needed by the flash targets, which
# take them from there when eliza/input/ lacks them.
################################################################################
META_QCOM_DIR  ?= $(CURDIR)/yocto/meta-qcom
YOCTO_DEPLOY    = $(CURDIR)/yocto/build/tmp/deploy/images/eliza-evk-emmc
YOCTO_FLASH     = $(YOCTO_DEPLOY)/core-image-base-eliza-evk-emmc.rootfs.qcomflash

.PHONY: yocto flash-yocto yocto-clean

yocto:
	@echo "WARNING: this build fetches and compiles a full Yocto stack."
	@echo "         It can take several hours depending on your machine and network."
	@echo "         For build issues consult: https://github.com/qualcomm-linux/meta-qcom/blob/main/README.md"
	@echo ""
	@if [ ! -d $(META_QCOM_DIR) ]; then \
		mkdir -p yocto; \
		git clone https://github.com/qualcomm-linux/meta-qcom $(META_QCOM_DIR); \
	fi
	KAS_BUILD_DIR=$(CURDIR)/yocto/build kas build $(META_QCOM_DIR)/ci/eliza-evk-emmc.yml
	mkdir -p $(CURDIR)/yocto/images
	ln -sfn $(YOCTO_FLASH) $(CURDIR)/yocto/images/eliza-evk-emmc.qcomflash
	@echo ""
	@echo "Yocto build complete. Flash artifacts are at:"
	@echo "  $(YOCTO_DEPLOY)"

# flash-yocto: Flash the complete, unmodified Yocto release image.
#
# Programs the pristine $(YOCTO_FLASH) qcomflash directory as-is (bootloader,
# firmware, efi.bin and rootfs.img) to check the board against the released
# BSP. No local build artifacts are substituted.
#
# NOTE: this overwrites whatever 'make flash-bootimage' / 'make flash-uki'
# installed. Re-run those afterward to restore your custom build.
flash-yocto:
	@if [ ! -f "$(YOCTO_FLASH)/$(FIREHOSE)" ]; then \
		echo "ERROR: Yocto flash image not found at $(YOCTO_FLASH)"; \
		echo "       Run 'make yocto' first to build the release image."; \
		exit 1; \
	fi
	cd $(YOCTO_FLASH) && \
		qdl --debug $(QDL_FLAGS) $(FIREHOSE) rawprogram*.xml patch*.xml

yocto-clean:
	rm -rf $(CURDIR)/yocto/meta-qcom

################################################################################
# flash-lava: Flash the loader + kernel to a lab board via LAVA (not USB).
#
# The LAVA lab boards are remote, so LAVA fetches a single flat tarball over
# HTTP onto its worker and runs qdl there (deploy: to: qdl + boot: method:
# qdl, storage: emmc). This target assembles exactly that tarball, uniting
# both flash sets so one LAVA job flashes what 'flash-bootimage' and
# 'flash-uki' would flash together:
#
#   loader: firehose, rawprogram0-bootimage, stock boot FW, GPT,
#           built tz.mbn + uefi.elf
#   kernel: rawprogram0-only-kernel (efi partition only), built efi.bin
#
# The combined qdl invocation the LAVA qdl boot method runs (storage: emmc):
#   qdl --storage emmc xbl_s_devprg_ns.melf \
#       rawprogram0-bootimage.xml rawprogram0-only-kernel.xml patch0.xml
#
# The tarball is flat (files at the root), so the LAVA job leaves 'path' unset.
# Output: eliza/output/eliza-flash.qcomflash.tar.gz
#
# NOTE: like flash-bootimage/flash-uki, this set does NOT include rootfs.img;
# the rootfs is the initramfs inside the UKI.
FLASH_LAVA_DIR           = $(CURDIR)/eliza/output/flash-lava
FLASH_LAVA_TARBALL       = $(CURDIR)/eliza/output/eliza-flash.qcomflash.tar.gz
FLASH_LAVA_YOCTO_TARBALL = $(CURDIR)/eliza/output/eliza-yocto.qcomflash.tar.gz

# Job definitions submitted after packaging (override on the command line, e.g.
# make flash-lava FLASH_LAVA_JOB=path/to/your.yaml).
FLASH_LAVA_JOB       ?= $(CURDIR)/eliza/lava/flash-lava.yaml
FLASH_LAVA_YOCTO_JOB ?= $(CURDIR)/eliza/lava/flash-lava-yocto.yaml

.PHONY: flash-lava flash-lava-package flash-lava-yocto flash-lava-yocto-package

# flash-lava packages the tarball, then hands it to eliza/lava/submit.sh,
# which uploads it and flashes a lab board (eliza/lava/README.md). To only
# build the tarball without touching the lab, run flash-lava-package.
flash-lava: flash-lava-package
	$(CURDIR)/eliza/lava/submit.sh $(FLASH_LAVA_TARBALL) $(FLASH_LAVA_JOB)

# Fetch the blobs only if eliza/input/ and the Yocto flash directory lack one
# of the files.
FLASH_LAVA_FILES  = $(sort $(FLASH_BOOTIMAGE_FILES) $(FLASH_UKI_FILES))
FLASH_LAVA_STAGED = $(notdir $(wildcard \
	$(addprefix $(CURDIR)/eliza/input/,$(FLASH_LAVA_FILES)) \
	$(addprefix $(YOCTO_FLASH)/,$(FLASH_LAVA_FILES))))

flash-lava-package: $(if $(filter-out $(FLASH_LAVA_STAGED),$(FLASH_LAVA_FILES)),$(BLOBS_STAMP))
	$(check-bootimage)
	$(check-uki)
	rm -rf $(FLASH_LAVA_DIR)
	@mkdir -p $(FLASH_LAVA_DIR)
	$(call resolve-files,$(FLASH_LAVA_FILES),$(FLASH_LAVA_DIR))
	$(call rawprogram0-bootimage,$(FLASH_LAVA_DIR))
	$(call rawprogram0-only-kernel,$(FLASH_LAVA_DIR))
	@rm -f "$(FLASH_LAVA_DIR)/rawprogram0.xml"
	cp $(TZ_MBN) $(FLASH_LAVA_DIR)/tz.mbn
	cp $(CURDIR)/eliza/output/uefi.elf $(CURDIR)/eliza/output/efi.bin $(FLASH_LAVA_DIR)/
	tar -czf $(FLASH_LAVA_TARBALL) -C $(FLASH_LAVA_DIR) .
	@echo ""
	@echo "LAVA flash tarball assembled: $(FLASH_LAVA_TARBALL)"
	@echo "  Contents (flat): firehose, rawprogram0-bootimage + rawprogram0-only-kernel,"
	@echo "                   patch0, GPT, boot FW, tz.mbn, uefi.elf, efi.bin"

################################################################################
# flash-lava-yocto: Flash the COMPLETE Yocto release to a lab board via LAVA.
#
# The LAVA counterpart of 'flash-yocto', as flash-lava is of flash-bootimage +
# flash-uki: the whole $(YOCTO_FLASH) directory (every partition including
# rootfs.img, with every patch) tarred as-is.
# Output: eliza/output/eliza-yocto.qcomflash.tar.gz
################################################################################
flash-lava-yocto: flash-lava-yocto-package
	$(CURDIR)/eliza/lava/submit.sh $(FLASH_LAVA_YOCTO_TARBALL) $(FLASH_LAVA_YOCTO_JOB)

flash-lava-yocto-package:
	@if [ ! -f "$(YOCTO_FLASH)/$(FIREHOSE)" ]; then \
		echo "ERROR: Yocto flash image not found at $(YOCTO_FLASH)"; \
		echo "       Run 'make yocto' first to build the release image."; \
		exit 1; \
	fi
	@if [ ! -f "$(YOCTO_FLASH)/rootfs.img" ]; then \
		echo "ERROR: rootfs.img not found in $(YOCTO_FLASH)"; \
		echo "       The Yocto flash set is incomplete: re-run 'make yocto'."; \
		exit 1; \
	fi
	tar -czf $(FLASH_LAVA_YOCTO_TARBALL) -C $(YOCTO_FLASH) .
	@echo "LAVA Yocto flash tarball assembled: $(FLASH_LAVA_YOCTO_TARBALL)"

################################################################################
# flash-lava-test: flash a lab board with this build and run the test plan
# eliza/lava/test-plan against it (qcom/lava/flash-lava-test.mk,
# qcom/lava/README.md).
#
# The rootfs is the initramfs in the UKI (efi.bin), which LAVA's overlay
# injection cannot reach, so the job rebuilds the UKI on the LAVA worker with
# the test overlay appended to the initramfs (the same ukify/mkfs.fat/mcopy
# recipe as 'uki'), puts it into a copy of the flash-lava tarball and flashes
# that. With no bootaa64.efi ingredient, the rebuilt UKI is also written as
# the removable-media boot entry, as the uki target does.
################################################################################
LAVA_DEVICE_TYPE        = eliza-evk-emmc
LAVA_QDL_STORAGE        = emmc
LAVA_QDL_RAWPROGRAM     = rawprogram0-bootimage.xml rawprogram0-only-kernel.xml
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
			  --efi-sector-size $(EFI_SECTOR_SIZE) --job-minutes 150

include qcom/lava/flash-lava-test.mk
