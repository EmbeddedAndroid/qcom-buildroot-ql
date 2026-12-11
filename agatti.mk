################################################################################
# agatti.mk: build system for the Arduino UNO Q (Qualcomm QRB2210, Agatti)
#
# Produces two independent boot artifacts:
#
#   EFI path  (default):
#     agatti/output/efi.bin     FAT image containing uki.efi (UKI)
#
#   Boot-image path:
#     agatti/output/tz.mbn      TF-A BL2 with a QTI signature (sign-bl2, QTI
#                               remote signing); without access to it, a
#                               QTI-signed tz.mbn goes in agatti/input/
#     agatti/output/uefi.elf    FIP image (BL31 + OP-TEE + U-Boot)
#
# Boot sequence: XBL -> TF-A BL2 -> TF-A BL31 -> OP-TEE OS -> U-Boot -> Linux
# XBL loads BL2 from the tz partition into IMEM at 0x0c100000 and uefi.elf
# from the uefi partition to DDR at 0x5f800000. BL31 runs natively, without
# QTISECLIB. Linux runs at EL2 and starts the ADSP through the OP-TEE PAS
# service. The board boots from eMMC.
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
#   verify-blobs   Verify the staged ADSP and GPU firmware against
#                  agatti/firmware.sha256 (a prereq of buildroot)
#
#   fetch-blobs    Download the QRB2210 boot binaries and the eMMC layout
#   flash-usb      Flash the whole edk2 layout via QDL (first flash of a board)
#   flash-bootimage   Flash tz.mbn + uefi.elf via QDL (checks input/ -> blobs)
#   flash-uki      Flash the updated efi.bin via QDL (checks input/ -> blobs)
#   flash-lava     Package a combined loader + kernel tarball and flash a remote
#                  lab board via LAVA (the counterpart of flash-usb)
#   flash-lava-test   Flash a lab board via LAVA and run agatti/lava/test-plan
#   *-clean        Per-component clean targets
#
# Configurable variables (override on the command line or in the environment)
# -----------------------------------------------------------------------------
#   LINUX_DEFCONFIG       Kernel defconfig to apply (default: defconfig)
#   U-BOOT_CONFIG         U-Boot defconfig (default: qcom_defconfig)
#   U_BOOT_DEVICE_TREE    U-Boot device tree (default: qcom/qrb2210-arduino-imola)
#   TF_A_FLAGS            Flags passed to the TF-A make invocation
#   LINUX_CMDLINE         Kernel command line embedded in the UKI
#   EFI_BIN_SIZE          Size of the generated FAT32 image (default: 512M)
#   TZ_PROFILE, CASS_CAPABILITY, QTI_SIGN_SERVER_URL, QTI_SIGN_SERVER_PORT
#                         QTI remote signing (sign-bl2)
################################################################################

################################################################################
# Platform
################################################################################
PLATFORM            = agatti
OPTEE_OS_PLATFORM   = qcom-agatti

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

# Root filesystem: compressed CPIO for use as initramfs
BR2_TARGET_GENERIC_ISSUE     = "OP-TEE embedded distrib for $(PLATFORM)"
BR2_TARGET_ROOTFS_CPIO       = y
BR2_TARGET_ROOTFS_CPIO_GZIP  = y

# TF-A, Linux, U-Boot and OP-TEE are built outside of Buildroot; the OP-TEE
# client, xtest and examples come from the br-ext packages.
BR2_LINUX_KERNEL              = n
# Overlay: the init scripts plus the firmware staged by the linux-firmware
# target (see below). No kernel modules: linux-defconfig sets
# CONFIG_MODULES=n.
BR2_ROOTFS_OVERLAY            = $(OVERLAY_DIR)
BR2_TARGET_ARM_TRUSTED_FIRMWARE = n
BR2_TARGET_OPTEE_OS           = n
BR2_TARGET_UBOOT              = n
BR2_PACKAGE_OPTEE_CLIENT      = n
BR2_PACKAGE_OPTEE_TEST        = n
BR2_PACKAGE_OPTEE_EXAMPLES    = n
BR2_PACKAGE_OPTEE_BENCHMARK   = n

# The modem (which runs the WCN3990 WLAN firmware) needs the QRTR name
# service, tqftpserv to read wlanmdsp.mbn from the rootfs and rmtfs for its
# EFS, all started by the agatti/overlay init scripts. rmtfs finds the rmtfs
# partitions through udev, hence eudev.
BR2_PACKAGE_QRTR_EXT      = y
BR2_PACKAGE_TQFTPSERV_EXT = y
BR2_PACKAGE_RMTFS_EXT     = y
BR2_ROOTFS_DEVICE_CREATION_DYNAMIC_EUDEV = y
BR2_PACKAGE_UTIL_LINUX = y
BR2_PACKAGE_UTIL_LINUX_LIBBLKID = y

# Userspace the board tests use: Wi-Fi, Bluetooth, audio, video and network.
BR2_PACKAGE_IW = y
BR2_PACKAGE_WPA_SUPPLICANT = y
BR2_PACKAGE_WPA_SUPPLICANT_NL80211 = y
BR2_PACKAGE_BLUEZ5_UTILS = y
BR2_PACKAGE_BLUEZ5_UTILS_CLIENT = y
BR2_PACKAGE_BLUEZ5_UTILS_DEPRECATED = y
BR2_PACKAGE_ALSA_UTILS = y
BR2_PACKAGE_ALSA_UTILS_APLAY = y
BR2_PACKAGE_ALSA_UTILS_AMIXER = y
BR2_PACKAGE_LIBV4L = y
BR2_PACKAGE_LIBV4L_UTILS = y
BR2_PACKAGE_ETHTOOL = y
BR2_PACKAGE_IPERF3 = y

# The test packages come from qcom/test.mk (TEST=y; the default is n), for
# the tests of the agatti/lava plans that it knows. Add a test here when a
# plan gains one.
QCOM_TESTS ?= boot-handoff remoteproc-smoke optee-xtest

# Commands the qcom-linux-testkit suites of the test plans need that BusyBox
# does not provide: taskset, and with TEST=y stat, pgrep and rngtest.
# Buildroot offers coreutils and procps-ng only with BUSYBOX_SHOW_OTHERS.
# taskset is an option of util-linux, which is in the rootfs whatever TEST
# is; Buildroot would not rebuild it for TEST=y.
BR2_PACKAGE_UTIL_LINUX_SCHEDUTILS = y
ifeq ($(TEST),y)
BR2_PACKAGE_BUSYBOX_SHOW_OTHERS = y
BR2_PACKAGE_COREUTILS = y
BR2_PACKAGE_PROCPS_NG = y
BR2_PACKAGE_RNG_TOOLS = y
endif

################################################################################
# Paths to repositories and tooling
################################################################################
TF_A_PATH    ?= $(ROOT)/arm-trusted-firmware
U-BOOT_PATH  ?= $(ROOT)/u-boot
LINUX_PATH   ?= $(ROOT)/linux

include common.mk
include toolchain.mk
include qcom/test.mk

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
	@echo "Arduino UNO Q (Qualcomm QRB2210, Agatti) build system"
	@echo ""
	@echo "Output targets  (write files to agatti/output/)"
	@echo "  make uki"
	@echo "    Intermediate: linux, buildroot"
	@echo "    Produces:     agatti/output/efi.bin  - FAT32 image with UKI (EFI boot path)"
	@echo ""
	@echo "  make bootimage"
	@echo "    Intermediate: optee-os, u-boot, tfa"
	@echo "    Produces:     agatti/output/uefi.elf - FIP image (BL31 + OP-TEE + U-Boot) at 0x5f800000"
	@echo "                  agatti/output/tz.mbn   - BL2 with a QTI signature (when CASS_CAPABILITY is set)"
	@echo ""
	@echo "Top-level targets"
	@echo "  all            Build OP-TEE OS, U-Boot, TF-A, Linux, Buildroot, efi.bin"
	@echo "  clean          Clean all components"
	@echo ""
	@echo "Component targets"
	@echo "  optee-os       Build OP-TEE OS"
	@echo "  u-boot         Build U-Boot (\$$(U-BOOT_CONFIG) + tfa-optee.config + arduino-uno-q.config)"
	@echo "  tfa            Build TF-A FIP + BL2, wrap the FIP into uefi.elf, sign BL2 into tz.mbn"
	@echo "  qtestsign-fetch  Clone qtestsign (signs uefi.elf, auto-invoked by tfa)"
	@echo "  sign-bl2       Sign the TF-A BL2 into tz.mbn (QTI remote signing)"
	@echo "  linux          Build the kernel + the board DTB (runs linux-defconfig if .config is absent)"
	@echo "  linux-defconfig  Apply \$$(LINUX_DEFCONFIG) and the agatti config (TEE/OP-TEE/PAS/KVM, MODULES=n)"
	@echo "  buildroot      Build the root filesystem"
	@echo "  verify-blobs   Verify the staged firmware (agatti/firmware.sha256)"
	@echo "  uki            Rebuild Buildroot rootfs + kernel, build UKI, write agatti/output/efi.bin"
	@echo ""
	@echo "Boot-image targets"
	@echo "  bootimage      Build uefi.elf (FIP) + tz.mbn (BL2 signed by sign-bl2)"
	@echo ""
	@echo "Flash targets"
	@echo "  flash-usb      Flash the whole edk2 layout (GPT, boot firmware, tz, uefi, efi)"
	@echo "                 via QDL from the flash-lava-package directory; the first"
	@echo "                 flash of a board (qdl 2.0 or later)"
	@echo "  flash-bootimage  Flash tz.mbn + uefi.elf to tz_a/tz_b and uefi_a/uefi_b via QDL"
	@echo "                 (boards already on the edk2 layout, qdl 2.4 or later)"
	@echo "                 The firehose programmer comes from agatti/input/, otherwise"
	@echo "                 from agatti/blobs/ ('make fetch-blobs')"
	@echo "  flash-uki      Flash efi.bin to the efi partition via QDL"
	@echo "  flash-lava     Package loader + kernel into a flat tarball and flash a"
	@echo "                 remote lab board via LAVA instead of local USB QDL."
	@echo "                 Output: agatti/output/agatti-flash.qcomflash.tar.gz"
	@echo "                 (the same layout as flash-usb)"
	@echo "  flash-lava-test  Flash a remote lab board via LAVA AND run the"
	@echo "                 suites of agatti/lava/test-plan against it"
	@echo "                 (LAVA_TEST_PLAN= for test-plan-optee, -connectivity"
	@echo "                 and -media); see agatti/lava/README.md"
	@echo ""
	@echo "Firmware blob targets"
	@echo "  fetch-blobs    Download the QRB2210 boot binaries and the qcom-ptool layout"
	@echo "                 Source: softwarecenter.qualcomm.com, github.com/qualcomm-linux"
	@echo "                 Output: agatti/blobs/  (flash targets use this as a fallback)"
	@echo "                 Lookup order: agatti/input/ -> agatti/blobs/"
	@echo "  fetch-blobs-clean  Remove agatti/blobs/"
	@echo ""
	@echo "Clean targets"
	@echo "  optee-os-clean, u-boot-clean, tfa-clean, linux-clean,"
	@echo "  buildroot-clean, uki-clean, bootimage-clean, linux-firmware-clean"
	@echo ""
	@echo "Configurable variables (override on the command line or in the environment)"
	@echo "  LINUX_DEFCONFIG       Kernel defconfig                    (default: defconfig)"
	@echo "  U-BOOT_CONFIG         U-Boot defconfig                    (default: qcom_defconfig)"
	@echo "  U_BOOT_DEVICE_TREE    U-Boot device tree                  (default: qcom/qrb2210-arduino-imola)"
	@echo "  TF_A_FLAGS            Flags for TF-A make                 (default: PLAT=uno_q SPD=opteed)"
	@echo "  LINUX_CMDLINE         Kernel command line in UKI          (default: root=/dev/ram0 rw console=ttyMSM0 ...)"
	@echo "  EFI_BIN_SIZE          Size of the FAT32 image             (default: 512M)"
	@echo "  SECTOOL               sectools with QTI-REMOTE signing    (default: sectools from PATH)"
	@echo "  TZ_PROFILE            TZ security profile for sign-bl2    (default: \$$(QTI_SIGN_DIR)/agatti_tz_security_profile.xml)"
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
# Configures with $(U-BOOT_CONFIG), board/qualcomm/tfa-optee.config
# (CONFIG_TEE/CONFIG_OPTEE) and arduino-uno-q.config. BL31 hands over no
# device tree, so U-Boot runs with the one it carries ($(U_BOOT_DEVICE_TREE)).
################################################################################
U-BOOT_EXPORTS       = CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"
U-BOOT_CONFIG       ?= qcom_defconfig
U-BOOT_FRAGMENTS    ?= tfa-optee.config arduino-uno-q.config
U_BOOT_DEVICE_TREE  ?= qcom/qrb2210-arduino-imola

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
#   agatti/output/tz.mbn   BL2 built by TF-A and signed into tz.mbn by sign-bl2
#                          (QTI remote signing). Without CASS_CAPABILITY tfa
#                          leaves it out; the flash targets then take
#                          agatti/input/tz.mbn.
#   agatti/output/uefi.elf FIP ELF (BL31 + OP-TEE OS + U-Boot) at 0x5f800000,
#                          with a qtestsign MBN v6 test signature. Linked
#                          here rather than by TF-A's generate_fip_elf.sh,
#                          which clones qtestsign unpinned.
################################################################################
TF_A_EXPORTS  = CROSS_COMPILE="$(AARCH64_CROSS_COMPILE)"
TF_A_FLAGS   ?= PLAT=uno_q SPD=opteed
FIP_LOAD_ADDR = 0x5f800000
# The tz partition, in bytes, and the FIP window BL2 reads at FIP_LOAD_ADDR
# (PLAT_QTI_FIP_MAXSIZE of TF-A uno_q; BL33 is loaded right after it).
TZ_PART_SIZE  = 4194304
FIP_MAX_SIZE  = 4194304

BL32_BIN      = $(OPTEE_OS_PATH)/out/arm/core/tee-raw.bin
BL33_BIN      = $(U-BOOT_PATH)/u-boot.bin
BL2_ELF       = $(TF_A_PATH)/build/uno_q/release/bl2/bl2.elf
FIP_BIN       = $(TF_A_PATH)/build/uno_q/release/fip.bin

# sectools with QTI remote signing (QTI-REMOTE) comes with the Qualcomm
# signing package; the public Software Center release lacks that mode.
SECTOOL      ?= sectools

# XBL authenticates the TZ image with the QTI authenticator even with secure
# boot disabled and rejects a qtestsign signature, so BL2 needs a QTI
# signature. The security profile, the capability and the signing server
# come with a Qualcomm signing account; none of them is needed to build.
QTI_SIGN_DIR         ?=
TZ_PROFILE           ?= $(QTI_SIGN_DIR)/agatti_tz_security_profile.xml
CASS_CAPABILITY      ?=
QTI_SIGN_SERVER_URL  ?=
QTI_SIGN_SERVER_PORT ?=

.PHONY: tfa tfa-clean sign-bl2 qtestsign-fetch

# sign-bl2: sign the freshly built BL2 into tz.mbn through the QTI remote
# signing service (CASS), then validate it.
sign-bl2:
	@[ -n "$(CASS_CAPABILITY)" ] || { echo "sign-bl2: set CASS_CAPABILITY"; exit 1; }
	@[ -n "$(QTI_SIGN_SERVER_URL)" ] || { echo "sign-bl2: set QTI_SIGN_SERVER_URL"; exit 1; }
	@[ -n "$(QTI_SIGN_SERVER_PORT)" ] || { echo "sign-bl2: set QTI_SIGN_SERVER_PORT"; exit 1; }
	@test -f "$(TZ_PROFILE)" || { echo "sign-bl2: $(TZ_PROFILE) not found: set QTI_SIGN_DIR or TZ_PROFILE"; exit 1; }
	@test -f $(BL2_ELF) || { echo "sign-bl2: $(BL2_ELF) not found: run 'make tfa' first"; exit 1; }
	@mkdir -p $(CURDIR)/agatti/output
	$(SECTOOL) secure-image $(BL2_ELF) \
		--outfile $(CURDIR)/agatti/output/tz.mbn.tmp \
		--image-id TZ \
		--security-profile $(TZ_PROFILE) \
		--qti --sign --signing-mode QTI-REMOTE \
		--cass-capability $(CASS_CAPABILITY) \
		--qti-remote-signing-server-url $(QTI_SIGN_SERVER_URL) \
		--qti-remote-signing-server-port $(QTI_SIGN_SERVER_PORT)
	$(SECTOOL) secure-image $(CURDIR)/agatti/output/tz.mbn.tmp --validate --qti \
		--image-id TZ --security-profile $(TZ_PROFILE)
	@[ $$(stat -c %s $(CURDIR)/agatti/output/tz.mbn.tmp) -le $(TZ_PART_SIZE) ] || \
		{ echo "ERROR: tz.mbn does not fit in the tz partition"; exit 1; }
	mv $(CURDIR)/agatti/output/tz.mbn.tmp $(CURDIR)/agatti/output/tz.mbn
	@echo "Signed BL2 -> agatti/output/tz.mbn (QTI remote signing)"

# qtestsign: test-signs uefi.elf (MBN v6, image type aboot); no secrets.
QTESTSIGN_PATH ?= $(ROOT)/qtestsign
QTESTSIGN_REPO ?= https://github.com/msm8916-mainline/qtestsign
QTESTSIGN_REV  ?= 0eef3b552b1ada848f22bad38ab2e40407307c5b
FIP_WORK        = $(CURDIR)/agatti/output/.fip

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
	@mkdir -p $(CURDIR)/agatti/output
	@# A tz.mbn signed from an earlier BL2 no longer matches this build.
	rm -f $(CURDIR)/agatti/output/tz.mbn
	@if [ -n "$(CASS_CAPABILITY)" ]; then \
		$(MAKE) --no-print-directory sign-bl2; \
	else \
		echo "NOTE: CASS_CAPABILITY is not set, so BL2 is not signed: run 'make sign-bl2'"; \
		echo "      or place a QTI-signed tz.mbn in agatti/input/"; \
	fi
	@[ $$(stat -c %s $(FIP_BIN)) -le $(FIP_MAX_SIZE) ] || \
		{ echo "ERROR: fip.bin is larger than the FIP window of BL2"; exit 1; }
	rm -rf $(FIP_WORK) && mkdir -p $(FIP_WORK)
	$(AARCH64_CROSS_COMPILE)objcopy -I binary -B aarch64 -O elf64-littleaarch64 \
		$(FIP_BIN) $(FIP_WORK)/fip.o
	$(AARCH64_CROSS_COMPILE)ld $(FIP_WORK)/fip.o -o $(FIP_WORK)/fip_unsigned.elf -EL \
		-T $(TF_A_PATH)/tools/qti/fip-elf.lds \
		--defsym=ELFENTRY=$(FIP_LOAD_ADDR) -Ttext=$(FIP_LOAD_ADDR)
	python3 $(QTESTSIGN_PATH)/qtestsign.py -v6 aboot \
		-o $(CURDIR)/agatti/output/uefi.elf $(FIP_WORK)/fip_unsigned.elf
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
# LINUX_ON_CONFIGS: the ADSP and modem PAS remoteprocs with the OP-TEE
# backend, GLINK over SMEM, QRTR, the Adreno 702 (DRM_MSM), the WCN3990
# WLAN and Bluetooth, Venus, the PM4125 audio codec, spidev for the MCU on
# spi5 and the watchdog sysfs interface.
# LINUX_OFF_CONFIGS: linux fails if one of them is set.
#   ARM_SMCCC_SOC_ID: the SMCCC SoC ID device registers before the Qualcomm
#   socinfo device and takes soc0, whose soc_id then reads jep106:0070:<id>;
#   the Qualcomm AI Runtime reads soc0's soc_id as a number and aborts. No
#   AI Runtime ships here; it stays off for consistency with talos, which
#   keeps soc0 on the Qualcomm socinfo device.
#
# Generates:
#   linux/arch/arm64/boot/vmlinuz.efi
#   linux/arch/arm64/boot/dts/qcom/qrb2210-arduino-imola-el2.dtb
################################################################################
LINUX_EXPORTS     = ARCH=arm64 CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"
LINUX_DEFCONFIG  ?= defconfig
LINUX_ON_CONFIGS  = \
	REMOTEPROC QCOM_Q6V5_PAS QCOM_SYSMON QCOM_PAS QCOM_PAS_TEE QCOM_SCM \
	RPMSG RPMSG_QCOM_GLINK RPMSG_QCOM_GLINK_SMEM QCOM_SMEM QCOM_SMP2P \
	QCOM_APCS_IPC QRTR QRTR_SMD QCOM_PD_MAPPER QCOM_SOCINFO MEMTEST DRM_MSM \
	QCOM_RMTFS_MEM ATH10K_SNOC BT_HCIUART_QCA VIDEO_QCOM_VENUS \
	SND_SOC_SM8250 SND_SOC_PM4125 SND_SOC_PM4125_SDW SPI_SPIDEV WATCHDOG_SYSFS
LINUX_OFF_CONFIGS = ARM_SMCCC_SOC_ID
LINUX_DT_MODEL    = Arduino UnoQ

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
		Image vmlinuz.efi qcom/qrb2210-arduino-imola-el2.dtb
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
#   agatti/output/efi.bin  FAT32 image (512 MiB, the efi partition)
################################################################################
LINUX_IMAGE   = $(LINUX_PATH)/arch/arm64/boot/vmlinuz.efi
LINUX_DTB     = $(LINUX_PATH)/arch/arm64/boot/dts/qcom/qrb2210-arduino-imola-el2.dtb
BR_INITRAMFS  = $(ROOT)/out-br/images/rootfs.cpio.gz
UKI_STUB      = $(CURDIR)/qcom/ukify/linuxaa64.efi.stub
EFI_BIN_SIZE  = 512M

LINUX_CMDLINE ?= \
	root=/dev/ram0 rw \
	console=ttyMSM0,115200 \
	earlycon \
	qcom_scm.download_mode=1

.PHONY: uki uki-clean

uki: linux buildroot
	@mkdir -p $(CURDIR)/agatti/output
	rm -f $(LINUX_PATH)/uki.efi $(CURDIR)/agatti/output/efi.bin
	ukify build \
		--linux=$(LINUX_IMAGE) \
		--initrd=$(BR_INITRAMFS) \
		--cmdline='$(strip $(LINUX_CMDLINE))' \
		--efi-arch=aa64 \
		--stub=$(UKI_STUB) \
		--os-release=@/etc/os-release \
		--devicetree=$(LINUX_DTB) \
		--output=$(LINUX_PATH)/uki.efi
	truncate -s $(EFI_BIN_SIZE) $(CURDIR)/agatti/output/efi.bin
	mkfs.fat -F 32 -S 512 $(CURDIR)/agatti/output/efi.bin
	mmd -i $(CURDIR)/agatti/output/efi.bin ::/EFI
	mmd -i $(CURDIR)/agatti/output/efi.bin ::/EFI/BOOT
	mmd -i $(CURDIR)/agatti/output/efi.bin ::/EFI/Linux
	mcopy -i $(CURDIR)/agatti/output/efi.bin $(LINUX_PATH)/uki.efi ::/EFI/Linux/uki.efi
	mcopy -i $(CURDIR)/agatti/output/efi.bin $(LINUX_PATH)/uki.efi ::/EFI/BOOT/bootaa64.efi

uki-clean:
	rm -f $(LINUX_PATH)/uki.efi $(CURDIR)/agatti/output/efi.bin

################################################################################
# Loader image (tz.mbn + uefi.elf)
#
# Builds the FIP (uefi.elf) via optee-os -> u-boot -> tfa. The tfa target
# builds the BL2 and, with CASS_CAPABILITY set, signs it into tz.mbn.
################################################################################
.PHONY: bootimage bootimage-clean

bootimage: optee-os u-boot tfa

bootimage-clean: tfa-clean optee-os-clean u-boot-clean
	rm -f agatti/output/tz.mbn agatti/output/uefi.elf

################################################################################
# Flash helpers
#
# The UNO Q boots from eMMC; qdl flashes it with the board in EDL:
#
#   flash-usb      The whole edk2 eMMC layout: the qcom-ptool GPT, the QRB2210
#                  boot binaries and this build's tz, uefi and efi, from the
#                  flash-lava-package directory (the rawprogram0.xml and
#                  patch0.xml LAVA flashes; qdl 2.0 or later for --storage).
#                  The first flash of a board: the ABL layout has tz, uefi and
#                  efi partitions too, but its XBL does not load uefi_a, so
#                  the targets below would leave it with no boot chain.
#                  xbl_config is not written (see WIPE_PARTS).
#
# flash-bootimage and flash-uki are for boards already on the edk2 layout
# (not run on hardware yet). They write only the partitions this build
# produces, each by name as the board's GPT has it (qdl 2.4 or later), and
# leave the partition table, the boot firmware (XBL, RPM, ...) and the rest
# of the eMMC as they are; both A and B slots are written so the boot chain
# cannot fall back to the images it replaces:
#
#   flash-bootimage   tz_a, tz_b (tz.mbn) and uefi_a, uefi_b (uefi.elf).
#                  Requires agatti/output/uefi.elf ('make bootimage') and a
#                  tz.mbn, from agatti/output/ (sign-bl2) or else
#                  agatti/input/.
#
#   flash-uki      efi (efi.bin). Requires agatti/output/efi.bin; run
#                  'make uki' first. Kernel-only update, without reflashing
#                  the loader.
#
#   flash-lava     Packages the loader + kernel sets into a single flat tarball
#                  (agatti/output/agatti-flash.qcomflash.tar.gz) and flashes a
#                  REMOTE lab board via LAVA, the counterpart of flash-usb.
#                  See agatti/lava/.
#
# Lab boards are left in whatever layout the previous job flashed, ABL or
# edk2, so the package always carries the whole edk2 layout.
#
# The firehose programmer is resolved agatti/input/ -> agatti/blobs/
# ('make fetch-blobs').
################################################################################
FIREHOSE = prog_firehose_ddr.elf
TZ_MBN   = $(firstword $(wildcard $(CURDIR)/agatti/output/tz.mbn $(CURDIR)/agatti/input/tz.mbn))

# <partition>:<sectors>:<image>, 512-byte sectors
FLASH_BOOTIMAGE_PARTS = \
	tz_a:8192:tz.mbn tz_b:8192:tz.mbn uefi_a:16384:uefi.elf uefi_b:16384:uefi.elf
FLASH_UKI_PARTS = efi:1048576:efi.bin

# resolve-files <files> <destination>: copy each file from agatti/input/ or
# agatti/blobs/, in that order.
define resolve-files
	@for f in $(1); do \
		if [ -f "$(CURDIR)/agatti/input/$$f" ]; then \
			cp "$(CURDIR)/agatti/input/$$f" "$(2)/$$f"; \
		elif [ -f "$(BLOBS_DIR)/$$f" ]; then \
			echo "Copying $$f from blobs directory..."; \
			cp "$(BLOBS_DIR)/$$f" "$(2)/$$f"; \
		else \
			echo "ERROR: $$f not found in agatti/input/ or $(BLOBS_DIR)"; \
			echo "       Run 'make fetch-blobs', or copy it manually to agatti/input/"; \
			exit 1; \
		fi; \
	done
endef

# check-sizes <dir> <parts>: check that each image in <dir> fits in its
# partition.
define check-sizes
	@cd "$(1)" && for p in $(2); do \
		set -- $$(echo $$p | tr : ' '); \
		[ $$(stat -L -c %s $$3) -le $$(($$2 * 512)) ] || \
			{ echo "ERROR: $$3 does not fit in $$1" >&2; exit 1; }; \
	done
endef

# qdl-writes <parts>: the qdl arguments writing each image to its partition.
qdl-writes = $(foreach p,$(1),write $(word 1,$(subst :, ,$(p))) $(word 3,$(subst :, ,$(p))))

define check-bootimage
	@if [ ! -f "$(CURDIR)/agatti/output/uefi.elf" ]; then \
		echo "ERROR: agatti/output/uefi.elf not found"; \
		echo "       Run 'make bootimage' first to build the boot chain."; \
		exit 1; \
	fi
	@if [ -z "$(TZ_MBN)" ]; then \
		echo "ERROR: no tz.mbn in agatti/output/ or agatti/input/"; \
		echo "       Run 'make sign-bl2' or place a QTI-signed tz.mbn in agatti/input/."; \
		exit 1; \
	fi
endef

define check-uki
	@if [ ! -f "$(CURDIR)/agatti/output/efi.bin" ]; then \
		echo "ERROR: agatti/output/efi.bin not found"; \
		echo "       Run 'make uki' first to build the UKI image."; \
		exit 1; \
	fi
endef

.PHONY: flash-usb flash-bootimage flash-uki

flash-usb: flash-lava-package
	cd $(FLASH_LAVA_DIR) && qdl --storage emmc $(FIREHOSE) rawprogram0.xml patch0.xml

flash-bootimage:
	$(check-bootimage)
	$(call resolve-files,$(FIREHOSE),$(CURDIR)/agatti/output)
	@# A link, not a copy, so a later input/tz.mbn is not shadowed by this one.
	@[ "$(TZ_MBN)" = "$(CURDIR)/agatti/output/tz.mbn" ] || ln -sf $(TZ_MBN) $(CURDIR)/agatti/output/tz.mbn
	$(call check-sizes,$(CURDIR)/agatti/output,$(FLASH_BOOTIMAGE_PARTS))
	cd $(CURDIR)/agatti/output && \
		qdl --storage emmc $(FIREHOSE) $(call qdl-writes,$(FLASH_BOOTIMAGE_PARTS))

flash-uki:
	$(check-uki)
	$(call resolve-files,$(FIREHOSE),$(CURDIR)/agatti/output)
	$(call check-sizes,$(CURDIR)/agatti/output,$(FLASH_UKI_PARTS))
	cd $(CURDIR)/agatti/output && \
		qdl --storage emmc $(FIREHOSE) $(call qdl-writes,$(FLASH_UKI_PARTS))

################################################################################
# fetch-blobs: Download the QRB2210 boot binaries and the eMMC layout
#
# The public QRB2210 boot binaries, the release meta-qcom
# (firmware-qcom-boot-qrb2210) builds from, provide the eMMC firehose
# programmer qdl loads in EDL and the boot firmware flash-lava-package writes.
# qcom-ptool provides the GPT and rawprogram of the edk2 layout. No Qualcomm
# account required.
#
# Output: agatti/blobs/. The flash targets check this directory as a fallback
# when a file is absent from agatti/input/.
################################################################################
BLOBS_VERSION  = 00021
BLOBS_DIR      = $(CURDIR)/agatti/blobs
BLOBS_STAMP    = $(BLOBS_DIR)/.fetch-complete-$(BLOBS_VERSION)-$(PTOOL_REVISION)

BOOTBIN_BASE   = https://softwarecenter.qualcomm.com/nexus/generic/product/chip/tech-package/QRB2210_bootbinaries.1.0/qrb2210_bootbinaries.1.0-test-device-public/$(BLOBS_VERSION)
BOOTBIN_ZIP    = Agatti_bootbinaries_$(BLOBS_VERSION).zip
BOOTBIN_URL    = $(BOOTBIN_BASE)/$(BOOTBIN_ZIP)
BOOTBIN_SHA256 = 26a8681834363cb8bc9e8149db27388406daf22af15d3b43c9649e180afb47f2
BOOT_FW_FILES  = xbl.elf rpm.mbn hypvm.mbn devcfg_iot.mbn qupv3fw.elf \
		 imagefv.elf uefi_dtbs.elf uefi_sec.mbn multi_image.mbn

PTOOL_REPO     = https://github.com/qualcomm-linux/qcom-ptool.git
# Pinned: qcom-ptool has no release tags and its platform-source format
# drifts on the default branch. Bump this deliberately (and re-test).
PTOOL_REVISION = 345605c4d50639e8e369891ebdbc6a0db9518450
PTOOL_DIR      = $(BLOBS_DIR)/qcom-ptool
PTOOL_PLATFORM = qrb2210-unoq/emmc-16GB-arduino
PTOOL_FILES    = gpt_main0.bin gpt_backup0.bin zeros_33sectors.bin \
		 rawprogram0.xml patch0.xml
# The modem EFS partitions get no image in the edk2 layout and sit where
# the ABL layout kept other data: the package writes zeros to them on every
# flash. rmtfs runs read-only (-r), so the modem's EFS writes never reach them.
# xbl_config is left alone: XBL loads it and the boot binaries do not ship
# one, so the board's own copy (same sectors in the ABL layout) has to stay.
WIPE_PARTS     = modemst1 modemst2 fsg fsc
WIPE_FILES     = zeros_256sectors.bin zeros_4096sectors.bin

.PHONY: fetch-blobs fetch-blobs-clean

fetch-blobs: $(BLOBS_STAMP)

$(BLOBS_STAMP):
	@mkdir -p $(BLOBS_DIR)
	@if ! echo "$(BOOTBIN_SHA256)  $(BLOBS_DIR)/$(BOOTBIN_ZIP)" | sha256sum --quiet -c 2>/dev/null; then \
		echo "Downloading QRB2210 boot binaries..."; \
		curl --retry 5 -s -S -L $(BOOTBIN_URL) -o $(BLOBS_DIR)/$(BOOTBIN_ZIP) || \
			{ rm -f $(BLOBS_DIR)/$(BOOTBIN_ZIP); exit 1; }; \
	fi
	@echo "$(BOOTBIN_SHA256)  $(BLOBS_DIR)/$(BOOTBIN_ZIP)" | sha256sum -c
	@rm -rf $(BLOBS_DIR)/bootbinaries
	@unzip -q -o $(BLOBS_DIR)/$(BOOTBIN_ZIP) -d $(BLOBS_DIR)/bootbinaries
	@for f in $(FIREHOSE) $(BOOT_FW_FILES); do \
		p=$$(find $(BLOBS_DIR)/bootbinaries -name $$f | head -n 1); \
		[ -n "$$p" ] || { echo "ERROR: no $$f in $(BOOTBIN_ZIP)"; exit 1; }; \
		cp -f "$$p" $(BLOBS_DIR)/$$f; \
	done
	@rm -rf $(BLOBS_DIR)/bootbinaries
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
	PLAT_DIR=$(PTOOL_DIR)/platforms/$(PTOOL_PLATFORM); \
	$$PTOOL gen_partition -i "$$PLAT_DIR/partitions.conf" -o "$$PLAT_DIR/partitions.xml" && \
	(cd "$$PLAT_DIR" && $$PTOOL ptool -x partitions.xml) && \
	for f in $(PTOOL_FILES); do cp -f "$$PLAT_DIR/$$f" $(BLOBS_DIR)/; done
	@# dtb.bin is a Yocto-built FAT image of kernel DTBs that the UKI does
	@# not need, and the rootfs is the initramfs in the UKI; dropping their
	@# entries keeps qdl from failing on a missing file.
	@sed -i -E '/filename="(dtb\.bin|rootfs\.img|userdata\.img)"/d' $(BLOBS_DIR)/rawprogram0.xml
	@re=$$(echo $(WIPE_PARTS) | tr ' ' '|'); \
	sed -i -E "s/(num_partition_sectors=\"([0-9]+)\".* filename=\")(\".* label=\"($$re)\")/\1zeros_\2sectors.bin\3/" \
		$(BLOBS_DIR)/rawprogram0.xml && \
	[ $$(grep -c -E "filename=\"zeros_[0-9]+sectors\.bin\".* label=\"($$re)\"" $(BLOBS_DIR)/rawprogram0.xml) -eq $(words $(WIPE_PARTS)) ] || \
		{ echo "ERROR: rawprogram0.xml does not zero every partition of WIPE_PARTS"; exit 1; }
	@for f in $(WIPE_FILES); do \
		n=$${f#zeros_}; head -c $$(($${n%sectors.bin} * 512)) /dev/zero > $(BLOBS_DIR)/$$f; \
	done
	@for f in $$(sed -n -E 's/.* filename="([^"]+)".*/\1/p' $(BLOBS_DIR)/rawprogram0.xml | sort -u); do \
		case " tz.mbn uefi.elf efi.bin $(PTOOL_FILES) $(WIPE_FILES) $(BOOT_FW_FILES) " in \
		*" $$f "*) ;; *) echo "ERROR: rawprogram0.xml names $$f, which no target provides"; exit 1 ;; esac; \
	done
	@touch $(BLOBS_STAMP)
	@echo "Blobs ready in $(BLOBS_DIR)/"

fetch-blobs-clean:
	rm -rf $(BLOBS_DIR)

################################################################################
# DSP, WLAN, Bluetooth, GPU and video firmware, staged into the buildroot
# overlay (agatti/overlay/lib/) by linux-firmware from linux-firmware:
#
#   /lib/firmware/qcom/qcm2290/  the ADSP and modem images the remoteproc
#                   firmware-name properties of the board DT name, their
#                   protection-domain lists, the Adreno 702 zap shader and
#                   wlanmdsp.mbn, which the modem reads over tqftpserv
#   /lib/firmware/ath10k/WCN3990/hw1.0/  the ath10k host firmware and board
#                   data
#   /lib/firmware/qca/  the WCN3988 Bluetooth patch and NVM
#   /lib/firmware/qcom/  the Adreno 702 SQE and the Venus firmware
#   /lib/firmware/  the licences and notices they are distributed under
#
# verify-blobs checks every staged file against agatti/firmware.sha256.
################################################################################
OVERLAY_DIR    = $(CURDIR)/agatti/overlay
# GitLab serves partial clones; git.kernel.org sends the whole tree.
FW_REPO       ?= https://gitlab.com/kernel-firmware/linux-firmware.git
FW_SRCREV     ?= 3d352ef53349097f8d922f559c3ea96012c7ddd0
FW_SOC         = qcom/qcm2290
FW_SOC_FILES   = a702_zap.mbn adsp.mbn adspr.jsn adsps.jsn adspua.jsn \
	modem.mbn modemr.jsn modemuw.jsn
# WHENCE links qcom/qcm2290/wlanmdsp.mbn to this file; it is copied there.
FW_WLANMDSP    = ath10k/WCN3990/hw1.0/qcm2290/wlanmdsp.mbn
FW_FILES       = qcom/a702_sqe.fw qcom/venus-6.0/venus.mbn \
	ath10k/WCN3990/hw1.0/board-2.bin ath10k/WCN3990/hw1.0/firmware-5.bin \
	ath10k/WCN3990/hw1.0/qcm2290/firmware-5.bin \
	qca/apbtfw11.tlv qca/apnv11.bin
FW_LICENSES    = LICENSE.qcom NOTICE.qcom LICENSE.QualcommAtheros_ath10k NOTICE.qca
FW_CLONE_DIR   = $(BLOBS_DIR)/linux-firmware
FW_SHA256      = $(CURDIR)/agatti/firmware.sha256

.PHONY: linux-firmware linux-firmware-clean verify-blobs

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
		$(addprefix /LICENSES/,$(FW_LICENSES)) $(addprefix /$(FW_SOC)/,$(FW_SOC_FILES)) \
		$(addprefix /,$(FW_FILES) $(FW_WLANMDSP))
	git -C $(FW_CLONE_DIR) checkout -q $(FW_SRCREV)
	rm -rf $(OVERLAY_DIR)/lib
	mkdir -p $(OVERLAY_DIR)/lib/firmware/$(FW_SOC)
	cp $(addprefix $(FW_CLONE_DIR)/LICENSES/,$(FW_LICENSES)) \
		$(OVERLAY_DIR)/lib/firmware/
	cd $(FW_CLONE_DIR)/$(FW_SOC) && cp $(FW_SOC_FILES) $(OVERLAY_DIR)/lib/firmware/$(FW_SOC)/
	cp $(FW_CLONE_DIR)/$(FW_WLANMDSP) $(OVERLAY_DIR)/lib/firmware/$(FW_SOC)/
	for f in $(FW_FILES); do \
		mkdir -p $(OVERLAY_DIR)/lib/firmware/$$(dirname $$f) && \
		cp $(FW_CLONE_DIR)/$$f $(OVERLAY_DIR)/lib/firmware/$$f || exit 1; \
	done
	@echo "linux-firmware staged in $(OVERLAY_DIR)/lib/firmware/ (pinned $(FW_SRCREV))"

linux-firmware-clean:
	rm -rf $(FW_CLONE_DIR) $(OVERLAY_DIR)/lib

verify-blobs: linux-firmware
	cd $(OVERLAY_DIR) && sha256sum --quiet -c $(FW_SHA256)
	@[ $$(cd $(OVERLAY_DIR) && find lib -type f | wc -l) -eq $$(wc -l < $(FW_SHA256)) ] || \
		{ echo "ERROR: $(OVERLAY_DIR) and $(FW_SHA256) list different files"; exit 1; }

################################################################################
# flash-lava: Flash the loader + kernel to a lab board via LAVA (not USB).
#
# The LAVA lab boards are remote, so LAVA fetches a single flat tarball over
# HTTP onto its worker and runs qdl there (deploy: to: qdl + boot: method:
# qdl, storage: emmc). This target assembles exactly that tarball, uniting
# both flash sets so one LAVA job flashes what 'flash-bootimage' and
# 'flash-uki' would flash together, tz.mbn, uefi.elf and efi.bin, on top of
# the edk2 layout from 'fetch-blobs': the qcom-ptool GPT, rawprogram0.xml and
# patch0.xml, the firehose programmer and the rest of the boot firmware.
#
# The qdl invocation the LAVA qdl boot method runs (storage: emmc):
#   qdl prog_firehose_ddr.elf rawprogram0.xml patch0.xml
#
# The tarball is flat (files at the root), so the LAVA job leaves 'path' unset.
# Output: agatti/output/agatti-flash.qcomflash.tar.gz
#
# NOTE: like flash-bootimage/flash-uki, this set does NOT include rootfs.img;
# the rootfs is the initramfs inside the UKI.
################################################################################
FLASH_LAVA_DIR     = $(CURDIR)/agatti/output/flash-lava
FLASH_LAVA_TARBALL = $(CURDIR)/agatti/output/agatti-flash.qcomflash.tar.gz

# Job definition submitted after packaging (override on the command line, e.g.
# make flash-lava FLASH_LAVA_JOB=path/to/your.yaml).
FLASH_LAVA_JOB ?= $(CURDIR)/agatti/lava/flash-lava.yaml

.PHONY: flash-lava flash-lava-package

# flash-lava packages the tarball, then hands it to agatti/lava/submit.sh,
# which uploads it and flashes a lab board (agatti/lava/README.md). To only
# build the tarball without touching the lab, run flash-lava-package.
flash-lava: flash-lava-package
	$(CURDIR)/agatti/lava/submit.sh $(FLASH_LAVA_TARBALL) $(FLASH_LAVA_JOB)

flash-lava-package: $(BLOBS_STAMP)
	$(check-bootimage)
	$(check-uki)
	rm -rf $(FLASH_LAVA_DIR)
	@mkdir -p $(FLASH_LAVA_DIR)
	$(call resolve-files,$(FIREHOSE) $(BOOT_FW_FILES) $(PTOOL_FILES) $(WIPE_FILES),$(FLASH_LAVA_DIR))
	cp $(TZ_MBN) $(FLASH_LAVA_DIR)/tz.mbn
	cp $(CURDIR)/agatti/output/uefi.elf $(CURDIR)/agatti/output/efi.bin $(FLASH_LAVA_DIR)/
	$(call check-sizes,$(FLASH_LAVA_DIR),$(FLASH_BOOTIMAGE_PARTS) $(FLASH_UKI_PARTS))
	tar -czf $(FLASH_LAVA_TARBALL) -C $(FLASH_LAVA_DIR) .
	@echo ""
	@echo "LAVA flash tarball assembled: $(FLASH_LAVA_TARBALL)"
	@echo "  Contents (flat): firehose, GPT, rawprogram0, patch0, boot firmware, tz.mbn, uefi.elf, efi.bin"

################################################################################
# flash-lava-test: flash a lab board with this build and run the test plan
# agatti/lava/test-plan against it (qcom/lava/flash-lava-test.mk,
# qcom/lava/README.md). The other suites are in test-plan-optee,
# test-plan-connectivity and test-plan-media, one job each
# (LAVA_TEST_PLAN=...), as the 2 GB UNO Q cannot boot them all in one
# initramfs.
#
# The rootfs is the initramfs in the UKI (efi.bin), which LAVA's overlay
# injection cannot reach, so the job rebuilds the UKI on the LAVA worker with
# the test overlay appended to the initramfs (the same ukify/mkfs.fat/mcopy
# recipe as 'uki', with 512-byte sectors), puts it into a copy of the
# flash-lava tarball and flashes that. With no bootaa64.efi ingredient, the
# rebuilt UKI is also written as the removable-media boot entry, as the uki
# target does.
################################################################################
LAVA_DEVICE_TYPE        = qrb2210-arduino-imola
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
LAVA_TEST_JOB_NAME     ?= agatti-$(notdir $(LAVA_TEST_PLAN))
LAVA_TEST_JOB_ARGS     += --firehose $(FIREHOSE) --efi-size $(EFI_BIN_SIZE) \
			  --efi-sector-size 512 --job-minutes 150 --test-minutes 100

include qcom/lava/flash-lava-test.mk
