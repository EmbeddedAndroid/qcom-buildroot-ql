################################################################################
# monaco.mk: build system for the Arduino VENTUNO Q (Qualcomm QCS8275, Monaco)
#
# Produces two independent boot artifacts:
#
#   EFI path  (default):
#     monaco/output/efi.bin     FAT image containing uki.efi (UKI)
#
#   Boot-image path:
#     monaco/output/tz.mbn      TF-A BL2 with a SWIV segment and a QTI
#                               signature (sign-bl2, QTI remote signing);
#                               without access to it, a QTI-signed tz.mbn
#                               goes in monaco/input/
#     monaco/output/uefi.elf    FIP image (BL31 + OP-TEE + U-Boot)
#
# Boot sequence: XBL -> TF-A BL2 -> TF-A BL31 -> OP-TEE OS -> U-Boot -> Linux
# XBL loads BL2 from the tz partition into system IMEM (0x14680000) and
# uefi.elf from the uefi partition to DDR at 0xaf000000. BL31 runs natively,
# without QTISECLIB. U-Boot moves the boot to the first Cortex-A55 before it
# starts Linux, which runs at EL2 and starts the ADSP, CDSP and GPDSP through
# the OP-TEE PAS service. The board boots from eMMC.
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
#   swiv-fetch     Download the SWIV tool (auto-invoked by sign-bl2)
#   sign-bl2       Add the SWIV segment to the TF-A BL2 and sign it into
#                  tz.mbn (QTI remote signing)
#   linux          Build the kernel and the board DTB
#   linux-defconfig Configure the kernel (auto-invoked by linux if needed)
#   buildroot      Build the root filesystem (via common.mk)
#   verify-blobs   Verify the staged DSP and GPU firmware and the FastRPC
#                  runtime against monaco/dsp-firmware.sha256 (a prereq of
#                  buildroot)
#
#   fetch-blobs    Download the QCS8300 firehose programmer (no Yocto build)
#   yocto          Clone meta-qcom-arduino and build the OE ventuno-q image via kas
#   flash-usb      Flash tz.mbn, uefi.elf and efi.bin over USB with the
#                  flash-lava tarball's rawprogram0.xml + patch0.xml (first flash)
#   flash-bootimage   Flash tz.mbn + uefi.elf via QDL (checks input/ -> yocto -> blobs)
#   flash-uki      Flash the updated efi.bin via QDL (checks input/ -> yocto -> blobs)
#   flash-yocto    Flash the complete unmodified Yocto release image via QDL
#   flash-lava     Package a combined loader + kernel tarball and flash a remote
#                  lab board via LAVA (the counterpart of flash-usb)
#   flash-lava-yocto  Package the COMPLETE Yocto release for LAVA (counterpart of
#                  flash-yocto; includes rootfs.img)
#   flash-lava-test   Flash a lab board via LAVA and run monaco/lava/test-plan
#   *-clean        Per-component clean targets
#
# Configurable variables (override on the command line or in the environment)
# -----------------------------------------------------------------------------
#   LINUX_DEFCONFIG       Kernel defconfig to apply (default: defconfig)
#   U-BOOT_CONFIG         U-Boot defconfig (default: qcom_defconfig)
#   U_BOOT_DEVICE_TREE    U-Boot device tree (default: qcom/monaco-arduino-monza)
#   TF_A_FLAGS            Flags passed to the TF-A make invocation
#   LINUX_CMDLINE         Kernel command line embedded in the UKI
#   EFI_BIN_SIZE          Size of the generated FAT32 image (default: 512M)
#   TZ_PROFILE, CASS_CAPABILITY, QTI_SIGN_SERVER_URL, QTI_SIGN_SERVER_PORT
#                         QTI remote signing (sign-bl2)
#   LAYOUT_OK             1: the board is on the qcom-ptool 0c91def eMMC
#                         layout flash-usb writes by sector
################################################################################

################################################################################
# Platform
################################################################################
PLATFORM            = monaco
OPTEE_OS_PLATFORM   = qcom-monaco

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

# QRTR userspace and the FastRPC daemon, started by the monaco/overlay init
# scripts: qrtr-ns registers the DSP protection domains, tqftpserv serves the
# DSP runtime from the apps rootfs, adsprpcd/cdsprpcd/gdsprpcd serve the
# FastRPC clients. Without them the DSP user PDs never come up.
BR2_PACKAGE_QRTR_EXT      = y
BR2_PACKAGE_TQFTPSERV_EXT = y
BR2_PACKAGE_FASTRPC_EXT   = y

# Root filesystem: compressed CPIO for use as initramfs
BR2_TARGET_GENERIC_ISSUE     = "OP-TEE embedded distrib for $(PLATFORM)"
BR2_TARGET_ROOTFS_CPIO       = y
BR2_TARGET_ROOTFS_CPIO_GZIP  = y

# TF-A, Linux, U-Boot and OP-TEE are built outside of Buildroot; the OP-TEE
# client, xtest and examples come from the br-ext packages.
BR2_LINUX_KERNEL              = n
# Overlay: the init scripts, the eth0 DHCP setup, and the firmware and DSP
# runtime staged by the linux-firmware and dsp-runtime targets (see below).
# No kernel modules: linux-defconfig sets CONFIG_MODULES=n.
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

include common.mk
include toolchain.mk
include qcom/test.mk

# The qcom-linux-testkit suites of monaco/lava/test-plan need ethtool,
# iperf3, bluetoothctl and rngtest (Ethernet, Bluetooth, hwrng), and stat and
# pgrep, which BusyBox leaves out by default (Wi-Fi, Bluetooth).
ifeq ($(TEST),y)
BR2_PACKAGE_BUSYBOX_CONFIG_FRAGMENT_FILES ?= "$(CURDIR)/monaco/busybox.fragment"
BR2_PACKAGE_ETHTOOL             ?= y
BR2_PACKAGE_IPERF3              ?= y
BR2_PACKAGE_BLUEZ5_UTILS        ?= y
BR2_PACKAGE_BLUEZ5_UTILS_CLIENT ?= y
BR2_PACKAGE_RNG_TOOLS           ?= y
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
	@echo "Arduino VENTUNO Q (Qualcomm QCS8275, Monaco) build system"
	@echo ""
	@echo "Output targets  (write files to monaco/output/)"
	@echo "  make uki"
	@echo "    Intermediate: linux, buildroot"
	@echo "    Produces:     monaco/output/efi.bin  - FAT32 image with UKI (EFI boot path)"
	@echo ""
	@echo "  make bootimage"
	@echo "    Intermediate: optee-os, u-boot, tfa"
	@echo "    Produces:     monaco/output/uefi.elf - FIP image (BL31 + OP-TEE + U-Boot) at 0xaf000000"
	@echo "                  monaco/output/tz.mbn   - BL2 with SWIV and a QTI signature (when CASS_CAPABILITY is set)"
	@echo ""
	@echo "Top-level targets"
	@echo "  all            Build OP-TEE OS, U-Boot, TF-A, Linux, Buildroot, efi.bin"
	@echo "  clean          Clean all components"
	@echo ""
	@echo "Component targets"
	@echo "  optee-os       Build OP-TEE OS"
	@echo "  u-boot         Build U-Boot (\$$(U-BOOT_CONFIG) + tfa-optee.config + arduino-ventuno-q.config)"
	@echo "  tfa            Build TF-A FIP + BL2, wrap the FIP into uefi.elf, sign BL2 into tz.mbn"
	@echo "  qtestsign-fetch  Clone qtestsign (signs uefi.elf, auto-invoked by tfa)"
	@echo "  swiv-fetch     Download the SWIV tool (auto-invoked by sign-bl2)"
	@echo "  sign-bl2       Add the SWIV segment to the TF-A BL2 and sign it into tz.mbn (QTI remote signing)"
	@echo "  linux          Build the kernel + the board DTB (runs linux-defconfig if .config is absent)"
	@echo "  linux-defconfig  Apply \$$(LINUX_DEFCONFIG) and the monaco config (TEE/OP-TEE/PAS/KVM, MODULES=n)"
	@echo "  buildroot      Build the root filesystem"
	@echo "  verify-blobs   Verify the staged firmware and DSP runtime (monaco/dsp-firmware.sha256)"
	@echo "  uki            Rebuild Buildroot rootfs + kernel, build UKI, write monaco/output/efi.bin"
	@echo ""
	@echo "Boot-image targets"
	@echo "  bootimage      Build uefi.elf (FIP) + tz.mbn (BL2 signed by sign-bl2)"
	@echo ""
	@echo "Flash targets"
	@echo "  flash-usb      Flash tz.mbn, uefi.elf and efi.bin over USB with the rawprogram0.xml"
	@echo "                 + patch0.xml of flash-lava-package, as the lab does (first flash;"
	@echo "                 qdl 2.0 or later). Writes by sector: needs LAYOUT_OK=1"
	@echo "  flash-bootimage  Flash tz.mbn + uefi.elf via QDL (tz and uefi of both slots)"
	@echo "                 The firehose programmer is taken from monaco/input/, the Yocto"
	@echo "                 flash directory or monaco/blobs/ ('make fetch-blobs')"
	@echo "  flash-uki      Flash efi.bin via QDL"
	@echo "                 Same fallback logic as flash-bootimage for the firehose programmer"
	@echo "                 flash-bootimage and flash-uki write by name (qdl 2.4 or later)"
	@echo "  flash-yocto    Flash the complete unmodified Yocto release via QDL"
	@echo "                 Programs every rawprogram*/patch* in the Yocto deploy dir"
	@echo "  flash-lava     Package loader + kernel into a flat tarball and flash a"
	@echo "                 remote lab board via LAVA instead of local USB QDL."
	@echo "                 Output: monaco/output/monaco-flash.qcomflash.tar.gz"
	@echo "                 (what flash-usb writes over USB; no rootfs)"
	@echo "  flash-lava-yocto  Package the COMPLETE Yocto release (rawprogram0/1 +"
	@echo "                 rootfs.img) for LAVA (monaco/output/monaco-yocto.qcomflash.tar.gz);"
	@echo "                 the LAVA counterpart of flash-yocto (needs 'make yocto')"
	@echo "  flash-lava-test  Flash a remote lab board via LAVA AND run"
	@echo "                 monaco/lava/test-plan (test-definitions and"
	@echo "                 qcom-linux-testkit suites); see qcom/lava/README.md"
	@echo ""
	@echo "Firmware blob targets (alternative to 'make yocto')"
	@echo "  fetch-blobs    Download the QCS8300 firehose programmer, no Yocto build needed"
	@echo "                 Source: softwarecenter.qualcomm.com (QCS8300 boot binaries)"
	@echo "                 Output: monaco/blobs/  (flash targets use this as a fallback)"
	@echo "                 Lookup order: monaco/input/ -> Yocto deploy dir -> monaco/blobs/"
	@echo "  fetch-blobs-clean  Remove monaco/blobs/"
	@echo ""
	@echo "Yocto targets"
	@echo "  yocto          Clone meta-qcom-arduino (if absent) and build the OE ventuno-q image via kas"
	@echo "                 Output: yocto/build/tmp/deploy/images/ventuno-q/"
	@echo "  yocto-clean    Remove the cloned meta-qcom-arduino directory"
	@echo ""
	@echo "Clean targets"
	@echo "  optee-os-clean, u-boot-clean, tfa-clean, linux-clean,"
	@echo "  buildroot-clean, uki-clean, bootimage-clean, yocto-clean,"
	@echo "  linux-firmware-clean, dsp-runtime-clean"
	@echo ""
	@echo "Configurable variables (override on the command line or in the environment)"
	@echo "  LINUX_DEFCONFIG       Kernel defconfig                    (default: defconfig)"
	@echo "  U-BOOT_CONFIG         U-Boot defconfig                    (default: qcom_defconfig)"
	@echo "  U_BOOT_DEVICE_TREE    U-Boot device tree                  (default: qcom/monaco-arduino-monza)"
	@echo "  TF_A_FLAGS            Flags for TF-A make                 (default: PLAT=monza SPD=opteed)"
	@echo "  LINUX_CMDLINE         Kernel command line in UKI          (default: root=/dev/ram0 rw console=ttyMSM0 ...)"
	@echo "  EFI_BIN_SIZE          Size of the FAT32 image             (default: 512M)"
	@echo "  SECTOOL               sectools with QTI-REMOTE signing    (default: sectools from PATH)"
	@echo "  TZ_PROFILE            TZ security profile for sign-bl2    (default: \$$(QTI_SIGN_DIR)/monaco_tz_security_profile.xml)"
	@echo "  CASS_CAPABILITY, QTI_SIGN_SERVER_URL, QTI_SIGN_SERVER_PORT  QTI remote signing"
	@echo "  LAYOUT_OK             1: board on the 0c91def eMMC layout (flash-usb)"

################################################################################
# OP-TEE OS
################################################################################
.PHONY: optee-os optee-os-clean

optee-os: optee-os-common

optee-os-clean: optee-os-clean-common

################################################################################
# U-Boot
#
# Configures with $(U-BOOT_CONFIG), board/qualcomm/tfa-optee.config
# (CONFIG_TEE/CONFIG_OPTEE) and arduino-ventuno-q.config. BL31 hands over no
# device tree, so U-Boot runs with the one it carries ($(U_BOOT_DEVICE_TREE)).
# The board fragment also makes U-Boot move the boot to the first Cortex-A55
# (MPIDR 0x10000) before it starts Linux: the Cortex-A78C cores have pointer
# authentication and the Cortex-A55 cores do not, and Linux refuses secondary
# CPUs that lack a feature its boot CPU has, so it boots on a Cortex-A55.
################################################################################
U-BOOT_EXPORTS       = CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"
U-BOOT_CONFIG       ?= qcom_defconfig
U-BOOT_FRAGMENTS    ?= tfa-optee.config arduino-ventuno-q.config
U_BOOT_DEVICE_TREE  ?= qcom/monaco-arduino-monza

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
#   monaco/output/tz.mbn   BL2 built by TF-A, with a SWIV segment, signed into
#                          tz.mbn by sign-bl2 (QTI remote signing). Without
#                          CASS_CAPABILITY tfa leaves it out; the flash
#                          targets then take monaco/input/tz.mbn.
#   monaco/output/uefi.elf FIP ELF (BL31 + OP-TEE OS + U-Boot) at 0xaf000000,
#                          with a qtestsign MBN v6 test signature. Linked
#                          here rather than by TF-A's generate_fip_elf.sh,
#                          which clones qtestsign unpinned.
################################################################################
TF_A_EXPORTS  = CROSS_COMPILE="$(AARCH64_CROSS_COMPILE)"
TF_A_FLAGS   ?= PLAT=monza SPD=opteed
FIP_LOAD_ADDR = 0xaf000000
# BL2 reads at most 4 MiB of FIP (PLAT_QTI_FIP_MAXSIZE), less than the uefi
# partition holds.
FIP_MAX_SIZE  = 4194304

BL32_BIN      = $(OPTEE_OS_PATH)/out/arm/core/tee-raw.bin
BL33_BIN      = $(U-BOOT_PATH)/u-boot.bin
BL2_ELF       = $(TF_A_PATH)/build/monza/release/bl2/bl2.elf
FIP_BIN       = $(TF_A_PATH)/build/monza/release/fip.bin

# sectools with QTI remote signing (QTI-REMOTE) comes with the Qualcomm
# signing package; the public Software Center release lacks that mode.
SECTOOL      ?= sectools

# XBL authenticates the TZ image with the QTI authenticator even with secure
# boot disabled, so BL2 needs a QTI signature, and on Monaco it also checks
# the SW image version (SWIV) segment of the image, which sign-bl2 adds with
# swiv_build_utility.py of qualcomm-linux/boot-firmware-ci before signing.
# The security profile, the capability and the signing server come with a
# Qualcomm signing account; none of them is needed to build.
QTI_SIGN_DIR         ?=
TZ_PROFILE           ?= $(QTI_SIGN_DIR)/monaco_tz_security_profile.xml
CASS_CAPABILITY      ?=
QTI_SIGN_SERVER_URL  ?=
QTI_SIGN_SERVER_PORT ?=

SWIV_REV     ?= eb3ccaa7cba4c8271657d12156ce4fa94e64eeae
SWIV_URL      = https://raw.githubusercontent.com/qualcomm-linux/boot-firmware-ci/$(SWIV_REV)/tools/swiv_build_utility.py
SWIV_SHA256   = 6dcdd4034249c76197881c76fd7c30296990053b2c5bcf28145c732f10c94cc9
SWIV_TOOL     = $(ROOT)/swiv/swiv_build_utility.py
BL2_SWIV_ELF  = $(CURDIR)/monaco/output/bl2-swiv.elf

.PHONY: tfa tfa-clean sign-bl2 qtestsign-fetch swiv-fetch

swiv-fetch:
	@if ! echo "$(SWIV_SHA256)  $(SWIV_TOOL)" | sha256sum --quiet -c 2>/dev/null; then \
		mkdir -p $(dir $(SWIV_TOOL)) && \
		curl --retry 5 -s -S -L $(SWIV_URL) -o $(SWIV_TOOL) || \
			{ rm -f $(SWIV_TOOL); exit 1; }; \
	fi
	echo "$(SWIV_SHA256)  $(SWIV_TOOL)" | sha256sum -c

# sign-bl2: add the SWIV segment to the freshly built BL2, sign it into tz.mbn
# through the QTI remote signing service (CASS), then validate it.
sign-bl2: swiv-fetch
	@[ -n "$(CASS_CAPABILITY)" ] || { echo "sign-bl2: set CASS_CAPABILITY"; exit 1; }
	@[ -n "$(QTI_SIGN_SERVER_URL)" ] || { echo "sign-bl2: set QTI_SIGN_SERVER_URL"; exit 1; }
	@[ -n "$(QTI_SIGN_SERVER_PORT)" ] || { echo "sign-bl2: set QTI_SIGN_SERVER_PORT"; exit 1; }
	@test -f "$(TZ_PROFILE)" || { echo "sign-bl2: $(TZ_PROFILE) not found: set QTI_SIGN_DIR or TZ_PROFILE"; exit 1; }
	@test -f $(BL2_ELF) || { echo "sign-bl2: $(BL2_ELF) not found: run 'make tfa' first"; exit 1; }
	@mkdir -p $(CURDIR)/monaco/output
	python3 $(SWIV_TOOL) $(BL2_SWIV_ELF) $(BL2_ELF) monaco
	$(SECTOOL) secure-image $(BL2_SWIV_ELF) \
		--outfile $(CURDIR)/monaco/output/tz.mbn.tmp \
		--image-id TZ \
		--security-profile $(TZ_PROFILE) \
		--qti --sign --signing-mode QTI-REMOTE \
		--cass-capability $(CASS_CAPABILITY) \
		--qti-remote-signing-server-url $(QTI_SIGN_SERVER_URL) \
		--qti-remote-signing-server-port $(QTI_SIGN_SERVER_PORT)
	$(SECTOOL) secure-image $(CURDIR)/monaco/output/tz.mbn.tmp --validate --qti \
		--image-id TZ --security-profile $(TZ_PROFILE)
	mv $(CURDIR)/monaco/output/tz.mbn.tmp $(CURDIR)/monaco/output/tz.mbn
	rm -f $(BL2_SWIV_ELF)
	@echo "Signed BL2 -> monaco/output/tz.mbn (QTI remote signing)"

# qtestsign: test-signs uefi.elf (MBN v6, image type aboot); no secrets.
QTESTSIGN_PATH ?= $(ROOT)/qtestsign
QTESTSIGN_REPO ?= https://github.com/msm8916-mainline/qtestsign
QTESTSIGN_REV  ?= 0eef3b552b1ada848f22bad38ab2e40407307c5b
FIP_WORK        = $(CURDIR)/monaco/output/.fip

qtestsign-fetch:
	[ -d $(QTESTSIGN_PATH) ] || git clone -q $(QTESTSIGN_REPO) $(QTESTSIGN_PATH)
	git -C $(QTESTSIGN_PATH) cat-file -e $(QTESTSIGN_REV) 2>/dev/null || \
		git -C $(QTESTSIGN_PATH) fetch -q $(QTESTSIGN_REPO)
	git -C $(QTESTSIGN_PATH) checkout -q $(QTESTSIGN_REV)

tfa: optee-os u-boot qtestsign-fetch
	$(TF_A_EXPORTS) $(MAKE) -C $(TF_A_PATH) -j$(shell nproc) $(TF_A_FLAGS) \
		BL32=$(BL32_BIN) \
		BL33=$(BL33_BIN) \
		fip all
	@[ $$(stat -c %s $(FIP_BIN)) -le $(FIP_MAX_SIZE) ] || \
		{ echo "ERROR: fip.bin is larger than the $(FIP_MAX_SIZE) bytes BL2 reads"; exit 1; }
	@mkdir -p $(CURDIR)/monaco/output
	@# A tz.mbn signed from an earlier BL2 no longer matches this build.
	rm -f $(CURDIR)/monaco/output/tz.mbn
	@if [ -n "$(CASS_CAPABILITY)" ]; then \
		$(MAKE) --no-print-directory sign-bl2; \
	else \
		echo "NOTE: CASS_CAPABILITY is not set, so BL2 is not signed: run 'make sign-bl2'"; \
		echo "      or place a QTI-signed tz.mbn in monaco/input/"; \
	fi
	rm -rf $(FIP_WORK) && mkdir -p $(FIP_WORK)
	$(AARCH64_CROSS_COMPILE)objcopy -I binary -B aarch64 -O elf64-littleaarch64 \
		$(FIP_BIN) $(FIP_WORK)/fip.o
	$(AARCH64_CROSS_COMPILE)ld $(FIP_WORK)/fip.o -o $(FIP_WORK)/fip_unsigned.elf -EL \
		-T $(TF_A_PATH)/tools/qti/fip-elf.lds \
		--defsym=ELFENTRY=$(FIP_LOAD_ADDR) -Ttext=$(FIP_LOAD_ADDR)
	python3 $(QTESTSIGN_PATH)/qtestsign.py -v6 aboot \
		-o $(CURDIR)/monaco/output/uefi.elf $(FIP_WORK)/fip_unsigned.elf
	rm -rf $(FIP_WORK)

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
# LINUX_ON_CONFIGS: PAS remoteprocs with the OP-TEE backend, GLINK over SMEM
# with the IPCC mailbox, QRTR and FastRPC, the DMA-BUF heaps FastRPC clients
# allocate from, the Adreno 623 (DRM_MSM, SA_GPUCC_8775P, which drives the
# QCS8300 GPU clock controller too), the EMAC with its SGMII SerDes and the
# QCA8081 PHY (without its driver phylink rejects 2500base-x and eth0 never
# comes up), the PCIe ports with the xHCI behind the switch, the QCA2066 Wi-Fi
# and Bluetooth, the PMIC MBG thermal monitor, and the watchdog's sysfs
# attributes. The arm64 defconfig builds most of them as modules, which
# MODULES=n turns into built-ins; listing them keeps a defconfig change from
# dropping them.
# LINUX_OFF_CONFIGS: linux fails if one of them is set.
#   ARM_SMCCC_SOC_ID: the SMCCC SoC ID device registers before the Qualcomm
#   socinfo device and takes soc0, whose soc_id then reads jep106:0070:<id>;
#   the Qualcomm AI Runtime reads soc0's soc_id as a number and aborts.
#
# The kernel has no combined EL2 DTB for this board, so linux builds the board
# DTB with symbols (-@) and applies monaco-el2.dtbo to it with fdtoverlay.
#
# Generates:
#   linux/arch/arm64/boot/vmlinuz.efi
#   linux/arch/arm64/boot/dts/qcom/monaco-arduino-monza-el2.dtb
################################################################################
LINUX_EXPORTS     = ARCH=arm64 CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"
LINUX_DEFCONFIG  ?= defconfig
LINUX_ON_CONFIGS  = \
	REMOTEPROC QCOM_Q6V5_PAS QCOM_SYSMON QCOM_PAS QCOM_PAS_TEE QCOM_SCM \
	RPMSG RPMSG_QCOM_GLINK RPMSG_QCOM_GLINK_SMEM QCOM_SMEM QCOM_SMP2P \
	QCOM_IPCC QCOM_AOSS_QMP QCOM_RPMHPD QRTR QRTR_SMD QCOM_PD_MAPPER \
	QCOM_FASTRPC CMA DMA_CMA DMABUF_HEAPS DMABUF_HEAPS_SYSTEM DMABUF_HEAPS_CMA \
	QCOM_SOCINFO MEMTEST DRM_MSM SA_GPUCC_8775P \
	STMMAC_ETH DWMAC_QCOM_ETHQOS PHY_QCOM_SGMII_ETH QCA808X_PHY \
	PCIE_QCOM PHY_QCOM_QMP_PCIE USB_XHCI_PCI ATH11K_PCI BT_HCIUART_QCA \
	QCOM_SPMI_MBG_TM WATCHDOG_SYSFS
LINUX_OFF_CONFIGS = ARM_SMCCC_SOC_ID
# The FastRPC runtime is picked by the DT model (see dsp-runtime).
LINUX_DT_MODEL    = Arduino VENTUNO Q
LINUX_DTS_DIR     = $(LINUX_PATH)/arch/arm64/boot/dts/qcom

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
		DTC_FLAGS_monaco-arduino-monza=-@ \
		Image vmlinuz.efi qcom/monaco-arduino-monza.dtb qcom/monaco-el2.dtbo
	$(LINUX_PATH)/scripts/dtc/fdtoverlay -i $(LINUX_DTS_DIR)/monaco-arduino-monza.dtb \
		-o $(LINUX_DTB) $(LINUX_DTS_DIR)/monaco-el2.dtbo
	$(LINUX_PATH)/scripts/dtc/dtc -q -I dtb -O dts $(LINUX_DTB) | \
		grep -qF 'model = "$(LINUX_DT_MODEL)";'

linux-clean:
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) clean
	rm -f $(LINUX_DTB)

################################################################################
# UKI: Unified Kernel Image (efi.bin)
#
# Bundles the kernel, DTB, initramfs, and command line into a single EFI
# binary using ukify, then builds a fresh FAT32 image holding it both as
#   EFI/Linux/uki.efi       Unified Kernel Image
#   EFI/BOOT/bootaa64.efi   the removable-media fallback boot entry, which
#                           U-Boot's bootefi bootmgr starts
# with 512-byte sectors, the eMMC block size (EFI_SECTOR_SIZE, which the
# flash-lava-test job uses too).
#
# Host dependencies:
#   apt install systemd-ukify mtools dosfstools
#
# Generates:
#   monaco/output/efi.bin  FAT32 image (512 MiB, the efi partition)
################################################################################
LINUX_IMAGE   = $(LINUX_PATH)/arch/arm64/boot/vmlinuz.efi
LINUX_DTB     = $(LINUX_DTS_DIR)/monaco-arduino-monza-el2.dtb
BR_INITRAMFS  = $(ROOT)/out-br/images/rootfs.cpio.gz
UKI_STUB      = $(CURDIR)/monaco/ukify/linuxaa64.efi.stub
EFI_BIN_SIZE  = 512M
EFI_SECTOR_SIZE = 512

LINUX_CMDLINE ?= \
	root=/dev/ram0 rw \
	console=ttyMSM0,115200 \
	earlycon \
	qcom_scm.download_mode=1

.PHONY: uki uki-clean

uki: linux buildroot
	@mkdir -p $(CURDIR)/monaco/output
	rm -f $(LINUX_PATH)/uki.efi $(CURDIR)/monaco/output/efi.bin
	ukify build \
		--linux=$(LINUX_IMAGE) \
		--initrd=$(BR_INITRAMFS) \
		--cmdline='$(strip $(LINUX_CMDLINE))' \
		--efi-arch=aa64 \
		--stub=$(UKI_STUB) \
		--os-release=@/etc/os-release \
		--devicetree=$(LINUX_DTB) \
		--output=$(LINUX_PATH)/uki.efi
	truncate -s $(EFI_BIN_SIZE) $(CURDIR)/monaco/output/efi.bin
	mkfs.fat -F 32 -S $(EFI_SECTOR_SIZE) $(CURDIR)/monaco/output/efi.bin
	mmd -i $(CURDIR)/monaco/output/efi.bin ::/EFI
	mmd -i $(CURDIR)/monaco/output/efi.bin ::/EFI/BOOT
	mmd -i $(CURDIR)/monaco/output/efi.bin ::/EFI/Linux
	mcopy -i $(CURDIR)/monaco/output/efi.bin $(LINUX_PATH)/uki.efi ::/EFI/Linux/uki.efi
	mcopy -i $(CURDIR)/monaco/output/efi.bin $(LINUX_PATH)/uki.efi ::/EFI/BOOT/bootaa64.efi

uki-clean:
	rm -f $(LINUX_PATH)/uki.efi $(CURDIR)/monaco/output/efi.bin

################################################################################
# Loader image (tz.mbn + uefi.elf)
#
# Builds the FIP (uefi.elf) via optee-os -> u-boot -> tfa. The tfa target
# builds the BL2 and, with CASS_CAPABILITY set, signs it into tz.mbn.
################################################################################
.PHONY: bootimage bootimage-clean

bootimage: optee-os u-boot tfa

bootimage-clean: tfa-clean optee-os-clean u-boot-clean
	rm -f monaco/output/tz.mbn monaco/output/uefi.elf

################################################################################
# Flash helpers
#
# The VENTUNO Q boots from eMMC. The flash targets write only the partitions
# this build produces and leave the partition table, the boot firmware (XBL,
# AOP, ...) and the CDT on the board as they are; both A and B slots are
# written so the boot chain cannot fall back to the images it replaces. The
# board is in EDL.
#
#   flash-usb      tz_a, tz_b, uefi_a, uefi_b and efi from the flash-lava
#                  directory, with the qdl arguments of the LAVA qdl method
#                  (without --serial and --skipblock): rawprogram0.xml (by
#                  sector, the layout below) and an empty patch0.xml. Needs
#                  qdl 2.0 or later (--storage). Writing by sector to a board
#                  on another layout overwrites other partitions, so it runs
#                  only with LAYOUT_OK=1, which states that the board runs a
#                  release on that layout ('make flash-yocto' puts it there).
#
# flash-bootimage and flash-uki write each image to its partition by name,
# looked up in the board's GPT, for later updates of one half. 'qdl write'
# needs qdl 2.4 or later. These two have not been run on hardware yet; the
# rawprogram path is the one the lab runs.
#
#   flash-bootimage   tz_a, tz_b (tz.mbn) and uefi_a, uefi_b (uefi.elf).
#                  Requires monaco/output/uefi.elf ('make bootimage') and a
#                  tz.mbn, from monaco/output/ (sign-bl2) or else
#                  monaco/input/.
#
#   flash-uki      efi (efi.bin). Requires monaco/output/efi.bin; run
#                  'make uki' first. Kernel-only update, without reflashing
#                  the loader.
#
#   flash-lava     Packages the loader + kernel sets into a single flat tarball
#                  (monaco/output/monaco-flash.qcomflash.tar.gz) and flashes a
#                  REMOTE lab board via LAVA, the counterpart of flash-usb.
#                  See monaco/lava/.
#                  The LAVA qdl method takes rawprogram XML, which addresses
#                  partitions by sector: the tarball's rawprogram0.xml uses
#                  the sectors below and so needs a board on that layout.
#   flash-lava-yocto  The LAVA counterpart of flash-yocto: packages the complete
#                  Yocto release (incl. rootfs.img) as a flat tarball
#                  (monaco/output/monaco-yocto.qcomflash.tar.gz) and flashes it
#                  to a remote lab board.
#
# The firehose programmer is resolved monaco/input/ -> Yocto deploy ->
# monaco/blobs/ ('make fetch-blobs').
################################################################################
FIREHOSE = prog_firehose_ddr.elf
TZ_MBN   = $(firstword $(wildcard $(CURDIR)/monaco/output/tz.mbn $(CURDIR)/monaco/input/tz.mbn))

# <partition>:<first sector>:<sectors>:<image>, 512-byte sectors. The sectors
# are the VENTUNO Q eMMC layout of qcom-ptool platforms/qcs8275-monza.yaml
# since 0c91def ("platforms: align qcs8275-monza eMMC partition order with
# UFS"), as meta-qcom pins it (41cbac4); flash-usb and the LAVA tarball
# write by them. 'make yocto' follows meta-qcom master, so a qcom-ptool bump
# that moves these partitions would need this table updated too.
FLASH_BOOTIMAGE_PARTS = \
	tz_a:307872:8000:tz.mbn tz_b:635008:8000:tz.mbn \
	uefi_a:158368:10240:uefi.elf uefi_b:485504:10240:uefi.elf
FLASH_UKI_PARTS = efi:3207312:1048576:efi.bin

# resolve-files <files> <destination>: copy each file from monaco/input/, the
# Yocto flash directory or monaco/blobs/, in that order.
define resolve-files
	@for f in $(1); do \
		if [ -f "$(CURDIR)/monaco/input/$$f" ]; then \
			cp "$(CURDIR)/monaco/input/$$f" "$(2)/$$f"; \
		elif [ -f "$(YOCTO_FLASH)/$$f" ]; then \
			echo "Copying $$f from Yocto flash directory..."; \
			cp "$(YOCTO_FLASH)/$$f" "$(2)/$$f"; \
		elif [ -f "$(BLOBS_DIR)/$$f" ]; then \
			echo "Copying $$f from blobs directory..."; \
			cp "$(BLOBS_DIR)/$$f" "$(2)/$$f"; \
		else \
			echo "ERROR: $$f not found in monaco/input/, $(YOCTO_FLASH), or $(BLOBS_DIR)"; \
			echo "       Run 'make fetch-blobs' or 'make yocto', or copy it manually to monaco/input/"; \
			exit 1; \
		fi; \
	done
endef

# check-sizes <dir> <parts>: check that each image in <dir> fits in its
# partition.
define check-sizes
	@cd "$(1)" && for p in $(2); do \
		set -- $$(echo $$p | tr : ' '); \
		[ $$(stat -L -c %s $$4) -le $$(($$3 * 512)) ] || \
			{ echo "ERROR: $$4 does not fit in $$1" >&2; exit 1; }; \
	done
endef

# qdl-writes <parts>: the qdl arguments writing each image to its partition.
qdl-writes = $(foreach p,$(1),write $(word 1,$(subst :, ,$(p))) $(word 4,$(subst :, ,$(p))))

# rawprogram <dir> <parts> <xml>: write <dir>/<xml> programming <parts>, after
# checking that each image in <dir> fits in its partition.
define rawprogram
	@cd "$(1)" && { \
		printf '<?xml version="1.0" ?>\n<data>\n'; \
		for p in $(2); do \
			set -- $$(echo $$p | tr : ' '); \
			[ $$(stat -L -c %s $$4) -le $$(($$3 * 512)) ] || \
				{ echo "ERROR: $$4 does not fit in $$1" >&2; exit 1; }; \
			echo "  <program SECTOR_SIZE_IN_BYTES=\"512\" file_sector_offset=\"0\" filename=\"$$4\" label=\"$$1\" num_partition_sectors=\"$$3\" physical_partition_number=\"0\" sparse=\"false\" start_sector=\"$$2\"/>"; \
		done; \
		printf '</data>\n'; \
	} > "$(1)/$(3)"
endef

# The partition table stays as it is, so there is nothing to patch.
define empty-patch
	@printf '<?xml version="1.0" ?>\n<patches>\n</patches>\n' > "$(1)/patch0.xml"
endef

define check-bootimage
	@if [ ! -f "$(CURDIR)/monaco/output/uefi.elf" ]; then \
		echo "ERROR: monaco/output/uefi.elf not found"; \
		echo "       Run 'make bootimage' first to build the boot chain."; \
		exit 1; \
	fi
	@if [ -z "$(TZ_MBN)" ]; then \
		echo "ERROR: no tz.mbn in monaco/output/ or monaco/input/"; \
		echo "       Run 'make sign-bl2' or place a QTI-signed tz.mbn in monaco/input/."; \
		exit 1; \
	fi
endef

define check-uki
	@if [ ! -f "$(CURDIR)/monaco/output/efi.bin" ]; then \
		echo "ERROR: monaco/output/efi.bin not found"; \
		echo "       Run 'make uki' first to build the UKI image."; \
		exit 1; \
	fi
endef

.PHONY: flash-bootimage flash-uki

flash-bootimage:
	$(check-bootimage)
	$(call resolve-files,$(FIREHOSE),$(CURDIR)/monaco/output)
	@# A link, not a copy, so a later input/tz.mbn is not shadowed by this one.
	@[ "$(TZ_MBN)" = "$(CURDIR)/monaco/output/tz.mbn" ] || ln -sf $(TZ_MBN) $(CURDIR)/monaco/output/tz.mbn
	$(call check-sizes,$(CURDIR)/monaco/output,$(FLASH_BOOTIMAGE_PARTS))
	cd $(CURDIR)/monaco/output && \
		qdl --storage emmc $(FIREHOSE) $(call qdl-writes,$(FLASH_BOOTIMAGE_PARTS))

flash-uki:
	$(check-uki)
	$(call resolve-files,$(FIREHOSE),$(CURDIR)/monaco/output)
	$(call check-sizes,$(CURDIR)/monaco/output,$(FLASH_UKI_PARTS))
	cd $(CURDIR)/monaco/output && \
		qdl --storage emmc $(FIREHOSE) $(call qdl-writes,$(FLASH_UKI_PARTS))

################################################################################
# fetch-blobs: Download the QCS8300 firehose programmer (no Yocto build)
#
# The flash targets need only the eMMC firehose programmer qdl loads in EDL;
# the rest of the boot firmware stays on the board. It comes from the public
# QCS8300 boot binaries, the release meta-qcom (firmware-qcom-boot-qcs8300)
# and the VENTUNO Q software image (meta-qcom-arduino) build from. No
# Qualcomm account required.
#
# Output: monaco/blobs/$(FIREHOSE). The flash targets check this directory as
# a fallback when the file is absent from monaco/input/ and the Yocto deploy
# directory.
################################################################################
BLOBS_VERSION  = 00150
BLOBS_DIR      = $(CURDIR)/monaco/blobs
BLOBS_STAMP    = $(BLOBS_DIR)/.fetch-complete-$(BLOBS_VERSION)

BOOTBIN_BASE   = https://softwarecenter.qualcomm.com/nexus/generic/product/chip/tech-package/QCS8300_bootbinaries.1.0/qcs8300_bootbinaries.1.0-test-device-public/$(BLOBS_VERSION)
BOOTBIN_ZIP    = QCS8300_bootbinaries_$(BLOBS_VERSION).zip
BOOTBIN_URL    = $(BOOTBIN_BASE)/$(BOOTBIN_ZIP)
BOOTBIN_SHA256 = d1f71348523bdf8c8eeebfa464f39cdb3a27772d2f41f70ddfb69e4f700fb4e7

.PHONY: fetch-blobs fetch-blobs-clean

fetch-blobs: $(BLOBS_STAMP) dsp-runtime

$(BLOBS_STAMP):
	@mkdir -p $(BLOBS_DIR)
	@if ! echo "$(BOOTBIN_SHA256)  $(BLOBS_DIR)/$(BOOTBIN_ZIP)" | sha256sum --quiet -c 2>/dev/null; then \
		echo "Downloading QCS8300 boot binaries..."; \
		curl --retry 5 -s -S -L $(BOOTBIN_URL) -o $(BLOBS_DIR)/$(BOOTBIN_ZIP) || \
			{ rm -f $(BLOBS_DIR)/$(BOOTBIN_ZIP); exit 1; }; \
	fi
	@echo "$(BOOTBIN_SHA256)  $(BLOBS_DIR)/$(BOOTBIN_ZIP)" | sha256sum -c
	@rm -rf $(BLOBS_DIR)/bootbinaries
	@unzip -q -o $(BLOBS_DIR)/$(BOOTBIN_ZIP) -d $(BLOBS_DIR)/bootbinaries
	cp -f $(BLOBS_DIR)/bootbinaries/QCS8300_bootbinaries/$(FIREHOSE) $(BLOBS_DIR)/$(FIREHOSE)
	@rm -rf $(BLOBS_DIR)/bootbinaries
	@touch $(BLOBS_STAMP)
	@echo "Firehose programmer ready in $(BLOBS_DIR)/"

fetch-blobs-clean:
	rm -rf $(BLOBS_DIR)

################################################################################
# DSP and GPU firmware and the FastRPC runtime, staged into the buildroot
# overlay (monaco/overlay/):
#
#   linux-firmware  /lib/firmware/qcom/qcs8300/  the ADSP, CDSP and GPDSP
#                   images the remoteproc firmware-name properties of the
#                   board DT name, their protection-domain lists, and the QUP
#                   serial engine firmware Linux loads for the engines nothing
#                   earlier in the boot has set up, from linux-firmware;
#                   /lib/firmware/qcom/ the Adreno 623 GMU firmware and SQE
#                   microcode; /lib/firmware/ LICENSE.qcom, LICENSE.qcom-2
#                   and qcom/NOTICE.txt, the terms they are distributed under;
#                   /lib/firmware/ath11k/QCA2066/ and /lib/firmware/qca/ the
#                   QCA2066 Wi-Fi firmware and the Bluetooth patch and NVM
#                   files (the NVM is picked by board id), with
#                   LICENSE.QualcommAtheros_ath10k and qca/NOTICE.txt.
#                   The EL2 DT turns the zap shader off, so its firmware is
#                   not installed.
#   dsp-runtime     /usr/share/qcom/  the FastRPC DSP runtime (fastrpc_shell_N,
#                   skels) from linux-msm/dsp-binaries and the conf.d yaml that
#                   maps the DT model to it.
#
# A DSP only loads a fastrpc_shell or skel whose segment hashes its signed
# image carries, so the runtime is the dsp-binaries runtime of the DSP build
# in FW_SRCREV: DSP.AT.1.0.1-00170-LEMANS-1 (DSP_BUILDS). The dsp-binaries
# Arduino Monza entry links the SA8775P-RIDE runtime, which those images
# reject, so the QCS8300-RIDE runtime of the same build is installed under
# the Arduino Monza path the conf.d yaml names (DSP_BOARD). Later
# linux-firmware revisions replace the qcs8300 CDSP image with a build
# dsp-binaries has no runtime for, so FW_SRCREV stays at this one.
# verify-blobs checks the pairs (qcom/scripts/dsp-runtime-check.py) and every
# staged file against monaco/dsp-firmware.sha256.
################################################################################
OVERLAY_DIR    = $(CURDIR)/monaco/overlay
# GitLab serves partial clones; git.kernel.org sends the whole tree.
FW_REPO       ?= https://gitlab.com/kernel-firmware/linux-firmware.git
FW_SRCREV     ?= 664f8b6adeba20be0960d9cb1b2ad8c5a4d7e0e3
FW_SOC         = qcom/qcs8300
FW_SOC_FILES   = adsp.mbn adspr.jsn adspua.jsn cdsp0.mbn cdspr.jsn gpdsp0.mbn qupv3fw.elf
FW_GPU_FILES   = qcom/a623_gmu.bin qcom/a650_sqe.fw
FW_WIFI_FILES  = $(addprefix ath11k/QCA2066/hw2.1/,amss.bin board-2.bin m3.bin Notice.txt)
FW_BT_FILES    = qca/hpbtfw21.tlv qca/hpnv21*
FW_LICENSES    = LICENSE.qcom LICENSE.qcom-2 qcom/NOTICE.txt \
		 LICENSE.QualcommAtheros_ath10k qca/NOTICE.txt
FW_CLONE_DIR   = $(BLOBS_DIR)/linux-firmware
DSP_REPO      ?= https://github.com/linux-msm/dsp-binaries.git
DSP_TAG       ?= 20260916
DSP_CLONE_DIR  = $(BLOBS_DIR)/dsp-binaries
DSP_SRC_BOARD  = qcs8300/Qualcomm/QCS8300-RIDE
DSP_BOARD      = qcs8300/Arduino/Monza
DSP_BUILDS     = adsp:DSP.AT.1.0.1-00170-LEMANS-1 cdsp:DSP.AT.1.0.1-00170-LEMANS-1 \
		 gdsp0:DSP.AT.1.0.1-00170-LEMANS-1
DSP_CONF       = hexagon-dsp-binaries-arduino-monza.yaml
DSP_PAIRS      = adsp.mbn:adsp cdsp0.mbn:cdsp gpdsp0.mbn:gdsp0
DSP_SHARE_DIR  = $(OVERLAY_DIR)/usr/share/qcom
FW_SHA256      = $(CURDIR)/monaco/dsp-firmware.sha256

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
	git -C $(FW_CLONE_DIR) sparse-checkout set --no-cone $(addprefix /,$(FW_LICENSES)) \
		$(addprefix /$(FW_SOC)/,$(FW_SOC_FILES)) $(addprefix /,$(FW_GPU_FILES)) \
		$(addprefix /,$(FW_WIFI_FILES)) $(foreach f,$(FW_BT_FILES),'/$(f)')
	git -C $(FW_CLONE_DIR) checkout -q $(FW_SRCREV)
	rm -rf $(OVERLAY_DIR)/lib
	mkdir -p $(OVERLAY_DIR)/lib/firmware/$(FW_SOC)
	cd $(FW_CLONE_DIR) && for f in $(FW_LICENSES) $(FW_GPU_FILES) $(FW_WIFI_FILES) $(FW_BT_FILES); do \
		mkdir -p $(OVERLAY_DIR)/lib/firmware/$$(dirname $$f) && \
		cp $$f $(OVERLAY_DIR)/lib/firmware/$$f || exit 1; \
	done
	cd $(FW_CLONE_DIR)/$(FW_SOC) && cp $(FW_SOC_FILES) $(OVERLAY_DIR)/lib/firmware/$(FW_SOC)/
	@echo "linux-firmware staged in $(OVERLAY_DIR)/lib/firmware/ (pinned $(FW_SRCREV))"

linux-firmware-clean:
	rm -rf $(FW_CLONE_DIR) $(OVERLAY_DIR)/lib

dsp-runtime: | $(OVERLAY_DIR)
	@mkdir -p $(BLOBS_DIR)
	[ "$$(git -C $(DSP_CLONE_DIR) describe --tags --exact-match 2>/dev/null)" = $(DSP_TAG) ] || { \
		rm -rf $(DSP_CLONE_DIR) && \
		git clone -q --depth=1 --filter=blob:none --no-checkout --branch $(DSP_TAG) \
			$(DSP_REPO) $(DSP_CLONE_DIR) && \
		git -C $(DSP_CLONE_DIR) sparse-checkout set conf.d scripts \
			$(foreach b,$(DSP_BUILDS),$(DSP_SRC_BOARD)/$(subst :,-,$(b))) && \
		git -C $(DSP_CLONE_DIR) checkout -q; }
	rm -rf $(OVERLAY_DIR)/usr
	mkdir -p $(DSP_SHARE_DIR)/conf.d
	for b in $(DSP_BUILDS); do \
		printf 'Install: %s\t%s\t%s\n' $(DSP_SRC_BOARD) $${b%%:*} $${b%%:*}-$${b#*:}; \
		printf 'Link: %s\t%s\n' $(DSP_SRC_BOARD)/dsp/$${b%%:*} $(DSP_BOARD)/dsp/$${b%%:*}; \
	done > $(BLOBS_DIR)/dsp-config.txt
	cd $(DSP_CLONE_DIR) && ./scripts/install.sh $(BLOBS_DIR)/dsp-config.txt $(DSP_SHARE_DIR)
	install -m 0644 $(DSP_CLONE_DIR)/conf.d/$(DSP_CONF) $(DSP_SHARE_DIR)/conf.d/
	grep -qxF '  $(LINUX_DT_MODEL):' $(DSP_SHARE_DIR)/conf.d/$(DSP_CONF)
	grep -qx '    DSP_LIBRARY_PATH: $(DSP_BOARD)/dsp' $(DSP_SHARE_DIR)/conf.d/$(DSP_CONF)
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
# Yocto / kas: OE image for the VENTUNO Q (ventuno-q machine)
#
# Clones meta-qcom-arduino (the Arduino board layer on top of meta-qcom) if
# not already present and builds its ventuno-q image via kas.
#
# Generates:
#   yocto/build/tmp/deploy/images/ventuno-q/
#
# The deploy directory has the firehose programmer the flash targets take
# from there when monaco/input/ lacks it.
################################################################################
META_QCOM_ARDUINO_DIR ?= $(CURDIR)/yocto/meta-qcom-arduino
YOCTO_DEPLOY    = $(CURDIR)/yocto/build/tmp/deploy/images/ventuno-q
YOCTO_FLASH     = $(YOCTO_DEPLOY)/core-image-base-ventuno-q.rootfs.qcomflash

.PHONY: yocto flash-yocto yocto-clean

yocto:
	@echo "WARNING: this build fetches and compiles a full Yocto stack."
	@echo "         It can take several hours depending on your machine and network."
	@echo "         For build issues consult: https://github.com/qualcomm-linux/meta-qcom/blob/main/README.md"
	@echo ""
	@if [ ! -d $(META_QCOM_ARDUINO_DIR) ]; then \
		mkdir -p yocto; \
		git clone https://github.com/qualcomm-linux/meta-qcom-arduino $(META_QCOM_ARDUINO_DIR); \
	fi
	KAS_BUILD_DIR=$(CURDIR)/yocto/build kas build yocto/meta-qcom-arduino/ci/ventuno-q.yml
	mkdir -p $(CURDIR)/yocto/images
	ln -sfn $(YOCTO_FLASH) $(CURDIR)/yocto/images/ventuno-q.qcomflash
	@echo ""
	@echo "Yocto build complete. Flash artifacts are at:"
	@echo "  $(YOCTO_DEPLOY)"

# flash-yocto: Flash the complete, unmodified Yocto release image.
#
# Programs the pristine $(YOCTO_FLASH) qcomflash directory as-is (partition
# table, boot firmware, CDT, efi.bin and rootfs.img) to check the board
# against the released BSP. No local build artifacts are substituted.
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
		qdl --debug --storage emmc $(FIREHOSE) rawprogram*.xml patch*.xml

yocto-clean:
	rm -rf $(META_QCOM_ARDUINO_DIR)

################################################################################
# flash-lava: Flash the loader + kernel to a lab board via LAVA (not USB).
#
# The LAVA lab boards are remote, so LAVA fetches a single flat tarball over
# HTTP onto its worker and runs qdl there (deploy: to: qdl + boot: method:
# qdl, storage: emmc). flash-lava-package assembles that tarball, uniting
# both flash sets so one LAVA job flashes what 'flash-bootimage' and
# 'flash-uki' would flash together: the firehose programmer, tz.mbn,
# uefi.elf, efi.bin, a rawprogram0.xml writing them to tz_a, tz_b, uefi_a,
# uefi_b and efi, and an empty patch0.xml.
#
# The qdl arguments of the LAVA qdl boot method (it adds --serial and
# --skipblock):
#   qdl --storage emmc prog_firehose_ddr.elf rawprogram0.xml patch0.xml
#
# The tarball is flat (files at the root), so the LAVA job leaves 'path' unset.
# Output: monaco/output/monaco-flash.qcomflash.tar.gz
#
# NOTE: like flash-bootimage/flash-uki, this set does NOT include rootfs.img;
# the rootfs is the initramfs inside the UKI.
FLASH_LAVA_DIR           = $(CURDIR)/monaco/output/flash-lava
FLASH_LAVA_TARBALL       = $(CURDIR)/monaco/output/monaco-flash.qcomflash.tar.gz
FLASH_LAVA_YOCTO_TARBALL = $(CURDIR)/monaco/output/monaco-yocto.qcomflash.tar.gz

# Job definitions submitted after packaging (override on the command line, e.g.
# make flash-lava FLASH_LAVA_JOB=path/to/your.yaml).
FLASH_LAVA_JOB       ?= $(CURDIR)/monaco/lava/flash-lava.yaml
FLASH_LAVA_YOCTO_JOB ?= $(CURDIR)/monaco/lava/flash-lava-yocto.yaml

.PHONY: flash-lava flash-lava-package flash-lava-yocto flash-lava-yocto-package

# flash-lava packages the tarball, then hands it to monaco/lava/submit.sh,
# which uploads it and flashes a lab board (monaco/lava/README.md). To only
# build the tarball without touching the lab, run flash-lava-package.
flash-lava: flash-lava-package
	$(CURDIR)/monaco/lava/submit.sh $(FLASH_LAVA_TARBALL) $(FLASH_LAVA_JOB)

flash-lava-package:
	$(check-bootimage)
	$(check-uki)
	rm -rf $(FLASH_LAVA_DIR)
	@mkdir -p $(FLASH_LAVA_DIR)
	$(call resolve-files,$(FIREHOSE),$(FLASH_LAVA_DIR))
	cp $(TZ_MBN) $(FLASH_LAVA_DIR)/tz.mbn
	cp $(CURDIR)/monaco/output/uefi.elf $(CURDIR)/monaco/output/efi.bin $(FLASH_LAVA_DIR)/
	$(call rawprogram,$(FLASH_LAVA_DIR),$(FLASH_BOOTIMAGE_PARTS) $(FLASH_UKI_PARTS),rawprogram0.xml)
	$(call empty-patch,$(FLASH_LAVA_DIR))
	tar -czf $(FLASH_LAVA_TARBALL) -C $(FLASH_LAVA_DIR) .
	@echo ""
	@echo "LAVA flash tarball assembled: $(FLASH_LAVA_TARBALL)"
	@echo "  Contents (flat): firehose, rawprogram0, patch0, tz.mbn, uefi.elf, efi.bin"

.PHONY: flash-usb check-emmc-layout

check-emmc-layout:
	@if [ "$(LAYOUT_OK)" != 1 ]; then \
		echo "ERROR: flash-usb writes by sector, for the qcom-ptool qcs8275-monza"; \
		echo "       eMMC layout since 0c91def. If the board runs a meta-qcom-arduino"; \
		echo "       release on that layout, run 'make flash-usb LAYOUT_OK=1'; if not,"; \
		echo "       run 'make flash-yocto' first."; \
		exit 1; \
	fi

# The LAVA qdl boot method's arguments, on a board attached over USB.
flash-usb: check-emmc-layout flash-lava-package
	cd $(FLASH_LAVA_DIR) && \
		qdl --storage emmc $(FIREHOSE) rawprogram0.xml patch0.xml

################################################################################
# flash-lava-yocto: Flash the COMPLETE Yocto release to a lab board via LAVA.
#
# The LAVA counterpart of 'flash-yocto', as flash-lava is of flash-usb: the
# whole $(YOCTO_FLASH) directory (rawprogram0/1 including
# rootfs.img, with every patch) tarred as-is.
# Output: monaco/output/monaco-yocto.qcomflash.tar.gz
################################################################################
flash-lava-yocto: flash-lava-yocto-package
	$(CURDIR)/monaco/lava/submit.sh $(FLASH_LAVA_YOCTO_TARBALL) $(FLASH_LAVA_YOCTO_JOB)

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
# monaco/lava/test-plan against it (qcom/lava/flash-lava-test.mk,
# qcom/lava/README.md).
#
# The rootfs is the initramfs in the UKI (efi.bin), which LAVA's overlay
# injection cannot reach, so the job rebuilds the UKI on the LAVA worker with
# the test overlay appended to the initramfs (the same ukify/mkfs.fat/mcopy
# recipe as 'uki'), puts it into a copy of the flash-lava tarball and flashes
# that. With no bootaa64.efi ingredient, the rebuilt UKI is also written as
# the removable-media boot entry, as the uki target does.
################################################################################
LAVA_DEVICE_TYPE        = monaco-arduino-monza
LAVA_QDL_STORAGE        = emmc
LAVA_QDL_RAWPROGRAM     = rawprogram0.xml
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
			   --efi-sector-size $(EFI_SECTOR_SIZE) \
			   --test-minutes 75 --job-minutes 150

include qcom/lava/flash-lava-test.mk
