################################################################################
# qcom/board.mk: the open boot stack of a Qualcomm board on which XBL starts
# TF-A BL2
#
# Boot sequence: XBL -> TF-A BL2 -> TF-A BL31 -> OP-TEE -> U-Boot -> Linux
# XBL loads TF-A BL2 from the tz partition and the uefi partition image to
# DDR at FIP_LOAD_ADDR, then starts BL2 at EL3. BL2 loads BL31, OP-TEE (BL32)
# and U-Boot (BL33) from the FIP in that image. U-Boot boots the UKI on the
# ESP through UEFI; the rootfs is the Buildroot initramfs inside the UKI.
#
# A board makefile sets the variables below and includes this file. The
# board files live in <PLATFORM>/ (overlay, input/README.md, lava/test-plan,
# dsp-firmware.sha256) and the outputs land in <PLATFORM>/output/:
#   bl2.elf     TF-A BL2, the TZ image before signing
#   tz.mbn      bl2.elf with a QTI signature (tz-qti-sign)
#   fip.elf     the FIP (BL31 + OP-TEE + U-Boot) wrapped in an ELF loaded at
#               FIP_LOAD_ADDR, with a qtestsign test signature
#   efi.bin     FAT32 ESP holding the UKI (kernel, DTB, initramfs)
#
# XBL authenticates the TZ image with the QTI authenticator even when secure
# boot is disabled, so tz.mbn needs a QTI signature: tz-qti-sign gets one
# through the QTI remote signing service (CASS). Without access to it, place
# a signed tz.mbn in <PLATFORM>/input/. Everything else builds and signs
# without secrets.
#
# Every invocation stamps BUILD_ID into each component it builds (TF-A build
# string, OP-TEE version, U-Boot and Linux versions, rootfs /etc/issue), so
# the console shows which build is running. <PLATFORM>/output/build-info.txt
# records the BUILD_ID of each output.
#
# Board variables
# -----------------------------------------------------------------------------
#   PLATFORM, BOARD_NAME   board directory and the name help prints
#   OPTEE_OS_PLATFORM      OP-TEE platform (qcom-<soc>)
#   TF_A_PLAT              TF-A platform
#   FIP_LOAD_ADDR          where XBL loads the uefi partition image
#   FIP_MBN_VERSION, FIP_MBN_TYPE
#                          qtestsign MBN version and image type of fip.elf
#   UEFI_PART_SIZE         size of the uefi partition, in bytes
#   U_BOOT_CONFIGS, U_BOOT_DEVICE_TREE
#   LINUX_DT               DTB the UKI carries (an -el2 one for Linux at EL2)
#   LINUX_BOARD_CONFIGS    kernel options the board needs built in
#   LINUX_CMDLINE_EXTRA    kernel command line after the console options
#   QTI_SECURITY_PROFILE   file name of the TZ security profile
#   QTI_SIGN_FLAGS         extra sectools flags (signature format, binding)
#   DSP_FW_REV, DSP_FW_DIR, DSP_FW_FILES, GPU_FW_FILES, DSP_BIN_TAG,
#   DSP_BIN_BOARD, DSP_BIN_BUILDS, DSP_BIN_CONF, DSP_DT_MODEL, DSP_PAIRS,
#   DSP_BOOTBINARIES_FILES see the dsp-firmware section
#   BOOTBINARIES_RELEASE, BOOTBINARIES_URL, BOOTBINARIES_SHA256
#                          the boot binaries release the board targets
#   FIREHOSE_NAME          firehose programmer file in BOOTBINARIES
#   FLASH_STORAGE, FLASH_SECTOR_SIZE
#                          ufs and 4096 (the default; flash-lava-test makes
#                          the ESP with 4096-byte sectors)
#   FLASH_LAVA_BOOTCHAIN, FLASH_LAVA_IMAGES, FLASH_LAVA_LUNS
#                          see the flash-lava-package section
#   LAVA_DEVICE_TYPE       LAVA device type (qcom/lava/flash-lava-test.mk)
#
# User variables (command line or environment): BUILD_ID TF_A_DEBUG
# TF_A_FLAGS U_BOOT_CONFIGS U_BOOT_DEVICE_TREE LINUX_DEFCONFIG LINUX_CMDLINE
# DSP_FW_REPO DSP_FW_REV BOOTBINARIES FIREHOSE QDL QDL_FLAGS TEST QCOM_TESTS;
# tz-qti-sign: SECTOOLS QTI_SIGN_DIR SECURITY_PROFILE CASS_CAPABILITY
# QTI_SIGN_SERVER_URL QTI_SIGN_SERVER_PORT
################################################################################

override COMPILE_NS_USER   := 64
override COMPILE_NS_KERNEL := 64
override COMPILE_S_USER    := 64
override COMPILE_S_KERNEL  := 64

# Evaluated once, so every component of an invocation gets the same value.
ifeq ($(origin BUILD_ID),undefined)
BUILD_ID := $(PLATFORM)-$(shell date -u +%y%m%d-%H%M%S)
endif

BOARD_DIR   = $(CURDIR)/$(PLATFORM)
BOARD_OUT   = $(BOARD_DIR)/output
BOARD_IN    = $(BOARD_DIR)/input
BOARD_BLOBS = $(BOARD_DIR)/blobs
BUILD_INFO  = $(BOARD_OUT)/build-info.txt

# Info level: OP-TEE prints its version, which carries BUILD_ID, at boot.
CFG_TEE_CORE_LOG_LEVEL ?= 2

BR2_TARGET_GENERIC_GETTY_PORT := ttyMSM0
BR2_TARGET_GENERIC_ISSUE       = "OP-TEE embedded distrib for $(PLATFORM) ($(BUILD_ID))"
BR2_TARGET_ROOTFS_CPIO         = y
BR2_TARGET_ROOTFS_CPIO_GZIP    = y

# OP-TEE OS, TF-A, U-Boot and Linux are built outside of Buildroot; the
# OP-TEE client, xtest and examples come from the br-ext packages.
BR2_LINUX_KERNEL                = n
BR2_TARGET_ARM_TRUSTED_FIRMWARE = n
BR2_TARGET_OPTEE_OS             = n
BR2_TARGET_UBOOT                = n
BR2_PACKAGE_OPTEE_CLIENT        = n
BR2_PACKAGE_OPTEE_TEST          = n
BR2_PACKAGE_OPTEE_EXAMPLES      = n
BR2_PACKAGE_OPTEE_BENCHMARK     = n

# DSP userspace: qrtr, tqftpserv and fastrpc, started by the qcom/overlay
# init scripts. The DSP firmware and the FastRPC runtime come from the
# dsp-firmware target.
BR2_PACKAGE_QRTR_EXT            = y
BR2_PACKAGE_TQFTPSERV_EXT       = y
BR2_PACKAGE_FASTRPC_EXT         = y
BR2_ROOTFS_OVERLAY              = $(CURDIR)/qcom/overlay $(wildcard $(BOARD_DIR)/overlay) $(DSP_OVERLAY)

# The path= attributes of manifests/$(PLATFORM).xml. OPTEE_OS_PATH,
# UBOOT_PATH and LINUX_PATH come from common.mk.
TF_A_PATH ?= $(ROOT)/arm-trusted-firmware

include common.mk
include toolchain.mk
include qcom/test.mk

# common.mk passes CFG_IN_TREE_EARLY_TAS on the OP-TEE make command line,
# which turns a platform's '+= qcom_pas/...' into a no-op. Linux needs the
# PAS TA to start the remoteprocs.
CFG_IN_TREE_EARLY_TAS += qcom_pas/cff7d191-7ca0-4784-af13-48223b9a4fbe

OPTEE_OS_COMMON_EXTRA_FLAGS += TEE_IMPL_VERSION=$(BUILD_ID)

# Buildroot rejects PATH entries containing spaces (Windows paths from WSL).
export PATH := $(shell echo "$$PATH" | tr ':' '\n' | grep -v ' ' | tr '\n' ':' | sed 's/:$$//')

################################################################################
# Top-level targets
################################################################################
.PHONY: all clean bootimage help

all: bootimage efi

clean: optee-os-clean u-boot-clean tfa-clean linux-clean buildroot-clean
	rm -f $(BOARD_OUT)/*.elf $(BOARD_OUT)/*.mbn $(BOARD_OUT)/*.bin \
	      $(BOARD_OUT)/*.efi $(BOARD_OUT)/*.dtb \
	      $(BUILD_INFO) $(BOARD_OUT)/SHA256SUMS

$(BOARD_OUT):
	mkdir -p $@

OUTPUT_FILES = bl2.elf tz.mbn fip.elf efi.bin

# record <output>[,<build id>]: note the BUILD_ID <output> was built with
# in build-info.txt (or, with no build id, drop its line) and refresh
# SHA256SUMS. Every writer of the two files goes through it: under make -j,
# fip and efi record at the same time.
record = flock $(BUILD_INFO).lock sh -c "touch $(BUILD_INFO) && \
	sed -i '/^$(1) /d' $(BUILD_INFO) && $(if $(2),echo '$(1) $(2)' >> $(BUILD_INFO) &&) \
	cd $(BOARD_OUT) && sha256sum \$$(ls $(OUTPUT_FILES) 2>/dev/null) > SHA256SUMS"

# id-of <output>: the BUILD_ID build-info.txt records for an output
id-of = $$(sed -n 's/^$(1) //p' $(BUILD_INFO))

help:
	@echo "$(BOARD_NAME) build system"
	@echo ""
	@echo "Boot flow: XBL -> TF-A BL2 (tz.mbn) -> BL31 -> OP-TEE -> U-Boot -> Linux"
	@echo ""
	@echo "Main targets:"
	@echo "  all            bootimage and efi"
	@echo "  bootimage      $(PLATFORM)/output/bl2.elf and fip.elf"
	@echo "  tz-qti-sign    $(PLATFORM)/output/tz.mbn from bl2.elf (QTI remote signing)"
	@echo "  efi            $(PLATFORM)/output/efi.bin (kernel UKI + Buildroot rootfs)"
	@echo "  fetch-bootbinaries  download $(BOOTBINARIES_RELEASE)"
	@echo "  flash-loader   write tz.mbn and fip.elf over qdl (board in EDL)"
	@echo "  flash-kernel   write efi.bin over qdl (board in EDL)"
	@echo "  flash-lava-package  qcomflash tarball of the boot chain, tz, uefi and efi"
	@echo "  flash-lava-test     flash a LAVA board and run $(PLATFORM)/lava/test-plan"
	@echo "  clean          clean all components and $(PLATFORM)/output/"
	@echo ""
	@echo "Component targets: optee-os u-boot tfa fip linux linux-defconfig"
	@echo "  buildroot dsp-firmware qtestsign-fetch, and the matching *-clean targets"

################################################################################
# OP-TEE OS (BL32): the raw image, loaded by BL2 from the FIP
################################################################################
.PHONY: optee-os optee-os-clean

BL32_BIN = $(OPTEE_OS_PATH)/out/arm/core/tee-raw.bin

optee-os: optee-os-common

optee-os-clean: optee-os-clean-common

################################################################################
# U-Boot (BL33). BL31 hands over no device tree, so U-Boot runs with the one
# it carries.
################################################################################
U_BOOT_OUTPUT = $(UBOOT_PATH)/.output-$(PLATFORM)
U_BOOT_BIN    = $(U_BOOT_OUTPUT)/u-boot.bin
U_BOOT_FLAGS  = -C $(UBOOT_PATH) O=$(U_BOOT_OUTPUT) \
		CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"

.PHONY: u-boot u-boot-clean

u-boot:
	mkdir -p $(U_BOOT_OUTPUT)
	$(MAKE) $(U_BOOT_FLAGS) $(U_BOOT_CONFIGS)
	$(MAKE) $(U_BOOT_FLAGS) -j$(shell nproc) LOCALVERSION=-$(BUILD_ID) \
		DEVICE_TREE=$(U_BOOT_DEVICE_TREE)
	grep -aq '$(BUILD_ID)' $(U_BOOT_BIN) || \
		{ echo "ERROR: $(U_BOOT_BIN) lacks $(BUILD_ID)"; exit 1; }

u-boot-clean:
	rm -rf $(U_BOOT_OUTPUT)

################################################################################
# TF-A: BL2 (the TZ image) and the FIP (BL31 + BL32 + BL33)
################################################################################
TF_A_FLAGS ?= PLAT=$(TF_A_PLAT) SPD=opteed
TF_A_DEBUG ?= 0
TF_A_BUILD  = $(TF_A_PATH)/build/$(TF_A_PLAT)/$(if $(filter 1,$(TF_A_DEBUG)),debug,release)

.PHONY: tfa tfa-clean

# TF-A does not rebuild when only BUILD_STRING changes; drop the objects that
# embed it so each build carries its own BUILD_ID.
tfa: optee-os u-boot | $(BOARD_OUT)
	rm -f $(TF_A_BUILD)/bl2/bl_common.o $(TF_A_BUILD)/bl2/bl2_main.o \
	      $(TF_A_BUILD)/bl31/bl_common.o $(TF_A_BUILD)/bl31/bl31_main.o
	CROSS_COMPILE="$(AARCH64_CROSS_COMPILE)" $(MAKE) -C $(TF_A_PATH) \
		-j$(shell nproc) $(TF_A_FLAGS) DEBUG=$(TF_A_DEBUG) \
		BUILD_STRING=$(BUILD_ID) \
		BL32=$(BL32_BIN) BL33=$(U_BOOT_BIN) fip all
	cp $(TF_A_BUILD)/bl2/bl2.elf $(BOARD_OUT)/bl2.elf
	grep -aq '$(BUILD_ID)' $(BOARD_OUT)/bl2.elf || \
		{ echo "ERROR: bl2.elf lacks $(BUILD_ID)"; exit 1; }
	$(call record,bl2.elf,$(BUILD_ID))

tfa-clean:
	CROSS_COMPILE="$(AARCH64_CROSS_COMPILE)" $(MAKE) -C $(TF_A_PATH) \
		$(TF_A_FLAGS) DEBUG=$(TF_A_DEBUG) clean

################################################################################
# fip.elf: XBL loads the uefi partition image as an ELF with an OEM
# signature, so the FIP is wrapped in an ELF loaded at FIP_LOAD_ADDR (with
# TF-A's tools/qti/fip-elf.lds) and given a qtestsign test signature.
################################################################################
QTESTSIGN_PATH ?= $(ROOT)/qtestsign
QTESTSIGN_REPO ?= https://github.com/msm8916-mainline/qtestsign
QTESTSIGN_REV  ?= 0eef3b552b1ada848f22bad38ab2e40407307c5b
FIP_WORK        = $(BOARD_OUT)/.fip

.PHONY: qtestsign-fetch fip

qtestsign-fetch:
	[ -d $(QTESTSIGN_PATH) ] || git clone -q $(QTESTSIGN_REPO) $(QTESTSIGN_PATH)
	git -C $(QTESTSIGN_PATH) cat-file -e $(QTESTSIGN_REV) 2>/dev/null || \
		git -C $(QTESTSIGN_PATH) fetch -q $(QTESTSIGN_REPO)
	git -C $(QTESTSIGN_PATH) checkout -q $(QTESTSIGN_REV)

fip: tfa qtestsign-fetch
	rm -rf $(FIP_WORK) && mkdir -p $(FIP_WORK)
	$(AARCH64_CROSS_COMPILE)objcopy -I binary -B aarch64 -O elf64-littleaarch64 \
		$(TF_A_BUILD)/fip.bin $(FIP_WORK)/fip.o
	$(AARCH64_CROSS_COMPILE)ld $(FIP_WORK)/fip.o -o $(FIP_WORK)/fip_unsigned.elf -EL \
		-T $(TF_A_PATH)/tools/qti/fip-elf.lds \
		--defsym=ELFENTRY=$(FIP_LOAD_ADDR) -Ttext=$(FIP_LOAD_ADDR)
	python3 $(QTESTSIGN_PATH)/qtestsign.py -v$(FIP_MBN_VERSION) $(FIP_MBN_TYPE) \
		-o $(BOARD_OUT)/fip.elf $(FIP_WORK)/fip_unsigned.elf
	rm -rf $(FIP_WORK)
	@# BL31, OP-TEE and U-Boot each carry BUILD_ID.
	[ $$(grep -ac '$(BUILD_ID)' $(BOARD_OUT)/fip.elf) -ge 3 ] || \
		{ echo "ERROR: fip.elf lacks $(BUILD_ID) in BL31, OP-TEE or U-Boot"; exit 1; }
	@[ $$(stat -c %s $(BOARD_OUT)/fip.elf) -le $(UEFI_PART_SIZE) ] || \
		{ echo "ERROR: fip.elf does not fit in the uefi partition"; exit 1; }
	$(call record,fip.elf,$(BUILD_ID))

# A tz.mbn signed from an earlier bl2.elf no longer matches; tz-qti-sign
# makes a new one.
bootimage: fip
	rm -f $(BOARD_OUT)/tz.mbn
	$(call record,tz.mbn)

################################################################################
# tz-qti-sign: tz.mbn from bl2.elf
#
# sectools signs bl2.elf as a TZ image through the QTI remote signing service
# and validates it. sectools, the board's TZ security profile and a CASS
# capability come from the Qualcomm signing package and account; none of
# them is needed to build.
################################################################################
SECTOOLS             ?= sectools
QTI_SIGN_DIR         ?=
SECURITY_PROFILE     ?= $(QTI_SIGN_DIR)/$(QTI_SECURITY_PROFILE)
CASS_CAPABILITY      ?=
QTI_SIGN_SERVER_URL  ?=
QTI_SIGN_SERVER_PORT ?=

.PHONY: tz-qti-sign

# require-var <name>: fail unless the variable is set
require-var = [ -n "$($(1))" ] || { echo "ERROR: set $(1) for QTI remote signing"; exit 1; }

tz-qti-sign:
	@$(call require-var,CASS_CAPABILITY)
	@$(call require-var,QTI_SIGN_SERVER_URL)
	@$(call require-var,QTI_SIGN_SERVER_PORT)
	@[ -f "$(SECURITY_PROFILE)" ] || \
		{ echo "ERROR: $(SECURITY_PROFILE) missing: set QTI_SIGN_DIR or SECURITY_PROFILE"; exit 1; }
	@[ -f $(BOARD_OUT)/bl2.elf ] || \
		{ echo "ERROR: $(PLATFORM)/output/bl2.elf missing: run 'make bootimage' first"; exit 1; }
	$(SECTOOLS) secure-image $(BOARD_OUT)/bl2.elf \
		--outfile $(BOARD_OUT)/tz.mbn.tmp \
		--image-id TZ \
		--security-profile $(SECURITY_PROFILE) \
		--qti --sign --signing-mode QTI-REMOTE $(QTI_SIGN_FLAGS) \
		--cass-capability $(CASS_CAPABILITY) \
		--qti-remote-signing-server-url $(QTI_SIGN_SERVER_URL) \
		--qti-remote-signing-server-port $(QTI_SIGN_SERVER_PORT)
	$(SECTOOLS) secure-image $(BOARD_OUT)/tz.mbn.tmp --validate --qti \
		--image-id TZ --security-profile $(SECURITY_PROFILE)
	mv $(BOARD_OUT)/tz.mbn.tmp $(BOARD_OUT)/tz.mbn
	id=$(call id-of,bl2.elf) && $(call record,tz.mbn,$$id)

################################################################################
# Linux kernel
#
# linux-defconfig applies LINUX_DEFCONFIG and the options below; linux runs it
# when there is no .config. The kernel has no modules, so everything the
# board needs is built in; linux fails if one of LINUX_ON_CONFIGS is not.
#
# LINUX_DSP_CONFIGS: PAS remoteprocs with the OP-TEE backend, GLINK over SMEM,
# QRTR and FastRPC, and the DMA-BUF heaps FastRPC clients allocate from.
# LINUX_OFF_CONFIGS: linux fails if one of them is set.
#   ARM_SMCCC_SOC_ID: the SMCCC SoC ID device registers before the Qualcomm
#   socinfo device and takes soc0, whose soc_id then reads jep106:0070:<id>;
#   the Qualcomm AI Runtime reads soc0's soc_id as a number and aborts.
################################################################################
LINUX_DSP_CONFIGS = \
	REMOTEPROC QCOM_Q6V5_PAS QCOM_SYSMON QCOM_PAS QCOM_PAS_TEE QCOM_SCM \
	RPMSG RPMSG_QCOM_GLINK RPMSG_QCOM_GLINK_SMEM QCOM_SMEM QCOM_SMP2P \
	QCOM_APCS_IPC QCOM_AOSS_QMP QCOM_RPMHPD QRTR QRTR_SMD QCOM_PD_MAPPER \
	QCOM_FASTRPC CMA DMA_CMA DMABUF_HEAPS DMABUF_HEAPS_SYSTEM DMABUF_HEAPS_CMA \
	QCOM_SOCINFO
LINUX_ON_CONFIGS  = $(LINUX_DSP_CONFIGS) MEMTEST $(LINUX_BOARD_CONFIGS)
LINUX_OFF_CONFIGS = ARM_SMCCC_SOC_ID
LINUX_EXPORTS     = ARCH=arm64 CROSS_COMPILE="$(CCACHE)$(AARCH64_CROSS_COMPILE)"
LINUX_DEFCONFIG  ?= defconfig
LINUX_DTB         = $(BOARD_OUT)/$(LINUX_DT).dtb
LINUX_IMAGE       = $(LINUX_PATH)/arch/arm64/boot/vmlinuz.efi

.PHONY: linux-defconfig linux linux-clean

linux-defconfig:
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) mrproper
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) $(LINUX_DEFCONFIG)
	$(LINUX_EXPORTS) $(LINUX_PATH)/scripts/config --file $(LINUX_PATH)/.config \
		-e TEE -e OPTEE -d QCOMTEE -e DEVTMPFS -e EFI -e EFI_STUB -e EFI_ZBOOT \
		-e VIRTUALIZATION -e KVM -d LOCALVERSION_AUTO -d MODULES \
		$(addprefix -d ,$(LINUX_OFF_CONFIGS)) $(addprefix -e ,$(LINUX_ON_CONFIGS))
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) olddefconfig

linux: | $(BOARD_OUT)
	@if [ ! -f $(LINUX_PATH)/.config ]; then \
		$(MAKE) -f $(firstword $(MAKEFILE_LIST)) linux-defconfig; \
	fi
	@for c in $(LINUX_ON_CONFIGS); do \
		grep -qx "CONFIG_$$c=y" $(LINUX_PATH)/.config || \
		{ echo "ERROR: CONFIG_$$c is not built in: run 'make linux-defconfig'"; exit 1; }; \
	done
	@for c in $(LINUX_OFF_CONFIGS); do \
		! grep -q "^CONFIG_$$c=" $(LINUX_PATH)/.config || \
		{ echo "ERROR: CONFIG_$$c is set: run 'make linux-defconfig'"; exit 1; }; \
	done
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) -j$(shell nproc) \
		LOCALVERSION=-$(BUILD_ID) Image vmlinuz.efi qcom/$(LINUX_DT).dtb
	grep -q -- '-$(BUILD_ID)$$' $(LINUX_PATH)/include/config/kernel.release || \
		{ echo "ERROR: the kernel release lacks $(BUILD_ID)"; exit 1; }
	cp $(LINUX_PATH)/arch/arm64/boot/dts/qcom/$(LINUX_DT).dtb $(LINUX_DTB)
	@# The FastRPC runtime is picked by the DT model (see dsp-firmware).
	$(LINUX_PATH)/scripts/dtc/dtc -q -I dtb -O dts $(LINUX_DTB) | \
		grep -qF 'model = "$(DSP_DT_MODEL)";'

linux-clean:
	$(LINUX_EXPORTS) $(MAKE) -C $(LINUX_PATH) clean
	rm -f $(LINUX_DTB)

################################################################################
# DSP and GPU firmware, fetched from linux-firmware (and the FastRPC runtime
# from dsp-binaries) into <PLATFORM>/blobs/dsp/ and staged into DSP_OVERLAY,
# a rootfs overlay:
#   /lib/firmware/$(DSP_FW_DIR)/  DSP_FW_FILES: the DSP images the remoteproc
#                                 firmware-name properties of the board DT
#                                 name, and their protection-domain lists;
#                                 DSP_BOOTBINARIES_FILES from BOOTBINARIES
#   /lib/firmware/                GPU_FW_FILES, and LICENSE.qcom and
#                                 NOTICE.qcom, the terms they are distributed
#                                 under
#   /usr/share/qcom/              the FastRPC DSP runtime (fastrpc_shell_N,
#                                 skels) and the conf.d yaml that maps the DT
#                                 model (DSP_DT_MODEL) to it
# A DSP only loads a fastrpc_shell or skel whose segment hashes its signed
# image carries, so the runtime is the dsp-binaries runtime of the DSP builds
# in DSP_FW_REV (DSP_BIN_BUILDS, <runtime directory>:<build>), checked
# against the images (DSP_PAIRS, <firmware>:<runtime directory>) by
# qcom/scripts/dsp-runtime-check.py. <PLATFORM>/dsp-firmware.sha256 holds
# the SHA-256 of every staged file, checked after staging.
################################################################################
# GitLab serves partial clones; git.kernel.org sends the whole tree.
DSP_FW_REPO  ?= https://gitlab.com/kernel-firmware/linux-firmware.git
DSP_BIN_REPO ?= https://github.com/linux-msm/dsp-binaries.git
DSP_FW_SHA256 = $(BOARD_DIR)/dsp-firmware.sha256
DSP_OUT       = $(BOARD_BLOBS)/dsp
DSP_OVERLAY   = $(DSP_OUT)/overlay
DSP_FW_GIT    = git -C $(DSP_OUT)/linux-firmware
DSP_BIN_GIT   = git -C $(DSP_OUT)/dsp-binaries
DSP_BIN_DIR   = $(DSP_OVERLAY)/usr/share/qcom/$(DSP_BIN_BOARD)/dsp

.PHONY: dsp-firmware dsp-firmware-clean

buildroot: dsp-firmware

dsp-firmware:
	mkdir -p $(DSP_OUT)
	$(DSP_FW_GIT) cat-file -e $(DSP_FW_REV) 2>/dev/null || { \
		rm -rf $(DSP_OUT)/linux-firmware && \
		git init -q $(DSP_OUT)/linux-firmware && \
		$(DSP_FW_GIT) fetch -q --depth=1 --filter=blob:none $(DSP_FW_REPO) $(DSP_FW_REV); }
	@# Set on every run, so a clone made for an earlier file list gets the new files.
	$(DSP_FW_GIT) sparse-checkout set --no-cone /LICENSES/LICENSE.qcom \
		/LICENSES/NOTICE.qcom $(addprefix /$(DSP_FW_DIR)/,$(DSP_FW_FILES)) \
		$(addprefix /,$(GPU_FW_FILES))
	$(DSP_FW_GIT) checkout -q $(DSP_FW_REV)
	[ "$$($(DSP_BIN_GIT) describe --tags --exact-match 2>/dev/null)" = $(DSP_BIN_TAG) ] || { \
		rm -rf $(DSP_OUT)/dsp-binaries && \
		git clone -q --depth=1 --filter=blob:none --no-checkout --branch $(DSP_BIN_TAG) \
			$(DSP_BIN_REPO) $(DSP_OUT)/dsp-binaries && \
		$(DSP_BIN_GIT) sparse-checkout set conf.d scripts \
			$(foreach b,$(DSP_BIN_BUILDS),$(DSP_BIN_BOARD)/$(lastword $(subst :, ,$(b)))) && \
		$(DSP_BIN_GIT) checkout -q; }
	rm -rf $(DSP_OVERLAY)
	mkdir -p $(DSP_OVERLAY)/lib/firmware/$(DSP_FW_DIR) $(DSP_OVERLAY)/usr/share/qcom/conf.d
	cp $(DSP_OUT)/linux-firmware/LICENSES/LICENSE.qcom \
		$(DSP_OUT)/linux-firmware/LICENSES/NOTICE.qcom $(DSP_OVERLAY)/lib/firmware/
	cd $(DSP_OUT)/linux-firmware/$(DSP_FW_DIR) && \
		cp $(DSP_FW_FILES) $(DSP_OVERLAY)/lib/firmware/$(DSP_FW_DIR)/
	for f in $(GPU_FW_FILES); do \
		mkdir -p $(DSP_OVERLAY)/lib/firmware/$$(dirname $$f) && \
		cp $(DSP_OUT)/linux-firmware/$$f $(DSP_OVERLAY)/lib/firmware/$$f || exit 1; \
	done
	for f in $(DSP_BOOTBINARIES_FILES); do \
		cp $(BOOTBINARIES)/$$f $(DSP_OVERLAY)/lib/firmware/$(DSP_FW_DIR)/ || \
			{ echo "ERROR: $$f missing from $(BOOTBINARIES)"; exit 1; }; \
	done
	for b in $(DSP_BIN_BUILDS); do \
		printf 'Install: %s\t%s\t%s\n' $(DSP_BIN_BOARD) $${b%%:*} $${b#*:}; \
	done > $(DSP_OUT)/$(PLATFORM)-config.txt
	cd $(DSP_OUT)/dsp-binaries && \
		./scripts/install.sh $(DSP_OUT)/$(PLATFORM)-config.txt $(DSP_OVERLAY)/usr/share/qcom
	install -m 0644 $(DSP_OUT)/dsp-binaries/conf.d/$(DSP_BIN_CONF) \
		$(DSP_OVERLAY)/usr/share/qcom/conf.d/
	grep -qxF '  $(DSP_DT_MODEL):' $(DSP_OVERLAY)/usr/share/qcom/conf.d/$(DSP_BIN_CONF)
	grep -qx '    DSP_LIBRARY_PATH: $(DSP_BIN_BOARD)/dsp' \
		$(DSP_OVERLAY)/usr/share/qcom/conf.d/$(DSP_BIN_CONF)
	python3 $(CURDIR)/qcom/scripts/dsp-runtime-check.py $(DSP_OUT)/dsp-binaries \
		$(foreach p,$(DSP_PAIRS),$(DSP_OVERLAY)/lib/firmware/$(DSP_FW_DIR)/$(word 1,$(subst :, ,$(p))):$(DSP_BIN_DIR)/$(word 2,$(subst :, ,$(p))))
	cd $(DSP_OVERLAY) && sha256sum --quiet -c $(DSP_FW_SHA256)
	@[ $$(cd $(DSP_OVERLAY) && find . -type f | wc -l) -eq $$(wc -l < $(DSP_FW_SHA256)) ] || \
		{ echo "ERROR: $(DSP_OVERLAY) and $(DSP_FW_SHA256) list different files"; exit 1; }

dsp-firmware-clean:
	rm -rf $(DSP_OUT)

################################################################################
# UKI and ESP (efi.bin)
#
# ukify bundles the kernel, the DTB, the Buildroot initramfs and the command
# line into one EFI binary. efi.bin is a FAT32 image holding it both as
# EFI/Linux/uki.efi and as the removable-media fallback EFI/BOOT/bootaa64.efi,
# which U-Boot's bootefi bootmgr starts. FLASH_SECTOR_SIZE sectors match the
# storage block size.
#
# Host dependencies: systemd-ukify mtools dosfstools
################################################################################
BR_INITRAMFS  = $(ROOT)/out-br/images/rootfs.cpio.gz
UKI_STUB     ?= $(CURDIR)/qcom/ukify/linuxaa64.efi.stub
EFI_BIN_SIZE ?= 512M

LINUX_CMDLINE ?= root=/dev/ram0 rw console=ttyMSM0,115200 earlycon $(LINUX_CMDLINE_EXTRA)

.PHONY: efi efi-clean

efi: linux buildroot | $(BOARD_OUT)
	grep -q '$(BUILD_ID)' $(ROOT)/out-br/target/etc/issue || \
		{ echo "ERROR: the rootfs /etc/issue lacks $(BUILD_ID)"; exit 1; }
	rm -f $(BOARD_OUT)/uki.efi $(BOARD_OUT)/efi.bin
	ukify build \
		--linux=$(LINUX_IMAGE) \
		--initrd=$(BR_INITRAMFS) \
		--cmdline='$(strip $(LINUX_CMDLINE))' \
		--efi-arch=aa64 \
		--stub=$(UKI_STUB) \
		--os-release=@/etc/os-release \
		--devicetree=$(LINUX_DTB) \
		--output=$(BOARD_OUT)/uki.efi
	truncate -s $(EFI_BIN_SIZE) $(BOARD_OUT)/efi.bin
	mkfs.fat -F 32 -S $(FLASH_SECTOR_SIZE) $(BOARD_OUT)/efi.bin
	mmd -i $(BOARD_OUT)/efi.bin ::/EFI ::/EFI/BOOT ::/EFI/Linux
	mcopy -i $(BOARD_OUT)/efi.bin $(BOARD_OUT)/uki.efi ::/EFI/Linux/uki.efi
	mcopy -i $(BOARD_OUT)/efi.bin $(BOARD_OUT)/uki.efi ::/EFI/BOOT/bootaa64.efi
	$(call record,efi.bin,$(BUILD_ID))

efi-clean:
	rm -f $(BOARD_OUT)/uki.efi $(BOARD_OUT)/efi.bin

################################################################################
# Boot binaries: the release the board targets (BOOTBINARIES_RELEASE), from
# the Qualcomm software center's public test-device packages. They hold the
# firehose programmer and the boot chain flash-lava-package writes.
# fetch-bootbinaries downloads BOOTBINARIES_URL, checks it against
# BOOTBINARIES_SHA256 and unpacks it into <PLATFORM>/blobs/bootbinaries/.
# Point BOOTBINARIES at an unpacked copy to skip the download.
################################################################################
BOOTBINARIES_DEFAULT = $(BOARD_BLOBS)/bootbinaries
BOOTBINARIES        ?= $(BOOTBINARIES_DEFAULT)
BOOTBINARIES_ZIP     = $(BOARD_BLOBS)/$(notdir $(BOOTBINARIES_URL))

.PHONY: fetch-bootbinaries

fetch-bootbinaries:
	mkdir -p $(BOARD_BLOBS)
	echo "$(BOOTBINARIES_SHA256)  $(BOOTBINARIES_ZIP)" | sha256sum --quiet -c 2>/dev/null || { \
		curl -fL --retry 3 -o $(BOOTBINARIES_ZIP).tmp $(BOOTBINARIES_URL) && \
		echo "$(BOOTBINARIES_SHA256)  $(BOOTBINARIES_ZIP).tmp" | sha256sum --quiet -c && \
		mv $(BOOTBINARIES_ZIP).tmp $(BOOTBINARIES_ZIP); }
	rm -rf $(BOOTBINARIES_DEFAULT)
	unzip -q -j -d $(BOOTBINARIES_DEFAULT) $(BOOTBINARIES_ZIP)
	touch $(BOOTBINARIES_STAMP)

# Fetch on demand, unless BOOTBINARIES points elsewhere. The stamp names the
# release, so a new BOOTBINARIES_SHA256 fetches again.
BOOTBINARIES_STAMP = $(BOOTBINARIES_DEFAULT)/.sha256-$(BOOTBINARIES_SHA256)
ifeq ($(BOOTBINARIES),$(BOOTBINARIES_DEFAULT))
BOOTBINARIES_DEP = $(BOOTBINARIES_STAMP)
$(BOOTBINARIES_DEP):
	$(MAKE) -f $(firstword $(MAKEFILE_LIST)) fetch-bootbinaries
endif

dsp-firmware: $(if $(DSP_BOOTBINARIES_FILES),$(BOOTBINARIES_DEP))
flash-loader flash-kernel flash-lava-package: $(BOOTBINARIES_DEP)

################################################################################
# Flashing over qdl (https://github.com/linux-msm/qdl) with the board in EDL.
# flash-loader writes only the tz and uefi partitions and flash-kernel the efi
# partition, so XBL and the rest of the firmware stay in place. Both A and B
# slots are written so the boot chain cannot fall back to the stock images.
#
# The firehose programmer comes from BOOTBINARIES. tz.mbn comes from
# <PLATFORM>/output/ (tz-qti-sign) or, when there is none, from
# <PLATFORM>/input/. A tz.mbn from tz-qti-sign has to come from the build
# that made fip.elf.
################################################################################
FIREHOSE          ?= $(BOOTBINARIES)/$(FIREHOSE_NAME)
FLASH_STORAGE     ?= ufs
FLASH_SECTOR_SIZE ?= 4096
QDL               ?= qdl
QDL_FLAGS         ?= --storage $(FLASH_STORAGE)
EFI_PARTITION     ?= efi
TZ_MBN             = $(firstword $(wildcard $(BOARD_OUT)/tz.mbn $(BOARD_IN)/tz.mbn))

.PHONY: flash-loader flash-kernel

# The inputs of flash-loader and flash-kernel (and flash-lava-package).
define check-loader
	@[ -f "$(FIREHOSE)" ] || \
		{ echo "ERROR: firehose programmer $(FIREHOSE) missing (see $(PLATFORM)/input/README.md)"; exit 1; }
	@[ -n "$(TZ_MBN)" ] || \
		{ echo "ERROR: no tz.mbn: run 'make tz-qti-sign' or place a signed tz.mbn in $(PLATFORM)/input/"; exit 1; }
	@[ -f $(BOARD_OUT)/fip.elf ] || \
		{ echo "ERROR: $(PLATFORM)/output/fip.elf missing: run 'make bootimage' first"; exit 1; }
	@[ "$(TZ_MBN)" != "$(BOARD_OUT)/tz.mbn" ] || \
		{ [ -n "$(call id-of,tz.mbn)" ] && \
		  [ "$(call id-of,tz.mbn)" = "$(call id-of,fip.elf)" ]; } || \
		{ echo "ERROR: tz.mbn and fip.elf are from different builds (see $(BUILD_INFO))"; exit 1; }
endef

define check-kernel
	@[ -f "$(FIREHOSE)" ] || \
		{ echo "ERROR: firehose programmer $(FIREHOSE) missing (see $(PLATFORM)/input/README.md)"; exit 1; }
	@[ -f $(BOARD_OUT)/efi.bin ] || \
		{ echo "ERROR: $(PLATFORM)/output/efi.bin missing: run 'make efi' first"; exit 1; }
endef

flash-loader:
	$(check-loader)
	$(QDL) $(QDL_FLAGS) $(FIREHOSE) \
		write tz_a $(TZ_MBN) write tz_b $(TZ_MBN) \
		write uefi_a $(BOARD_OUT)/fip.elf write uefi_b $(BOARD_OUT)/fip.elf

flash-kernel:
	$(check-kernel)
	$(QDL) $(QDL_FLAGS) $(FIREHOSE) write $(EFI_PARTITION) $(BOARD_OUT)/efi.bin

################################################################################
# flash-lava-package: the flat qcomflash tarball a LAVA job flashes instead
# of a board on USB
#
# LAVA fetches a flat qcomflash tarball over HTTP and runs qdl next to the
# board. Lab jobs leave the boards on whatever boot chain they flashed, so
# the tarball carries the BOOTBINARIES boot chain (FLASH_LAVA_BOOTCHAIN)
# together with what flash-loader and flash-kernel write (FLASH_LAVA_IMAGES:
# tz_a, tz_b, uefi_a, uefi_b and the ESP). CDT, DDR training data, persist
# and the partition tables are not touched. LAVA passes qdl rawprogram files,
# not partition names, so the tarball carries rawprogram<N>.xml with the
# sectors of those partitions in the board's layout (qcom-ptool
# platforms/<board>/<storage>, which the lab's stock images write), and empty
# patch files.
#
# Both lists hold <LUN>:<partition>:<first sector>:<sectors>:<image>, in
# FLASH_SECTOR_SIZE sectors. Images of FLASH_LAVA_BOOTCHAIN come from
# BOOTBINARIES under their own names; FLASH_LAVA_IMAGES name tz.mbn, fip.elf
# and efi.bin, this build's.
################################################################################
FLASH_LAVA_DIR     = $(BOARD_OUT)/flash-lava
FLASH_LAVA_TARBALL = $(BOARD_OUT)/$(PLATFORM)-flash.qcomflash.tar.gz
FLASH_LAVA_PARTS   = $(FLASH_LAVA_BOOTCHAIN) $(FLASH_LAVA_IMAGES)

.PHONY: flash-lava-package

flash-lava-package:
	$(check-loader)
	$(check-kernel)
	rm -rf $(FLASH_LAVA_DIR)
	mkdir -p $(FLASH_LAVA_DIR)
	cp $(FIREHOSE) $(FLASH_LAVA_DIR)/$(FIREHOSE_NAME)
	for p in $(FLASH_LAVA_BOOTCHAIN); do \
		f=$${p##*:}; [ -f $(FLASH_LAVA_DIR)/$$f ] && continue; \
		cp $(BOOTBINARIES)/$$f $(FLASH_LAVA_DIR)/ || \
			{ echo "ERROR: $$f missing from $(BOOTBINARIES)"; exit 1; }; \
	done
	cp $(TZ_MBN) $(FLASH_LAVA_DIR)/tz.mbn
	cp $(BOARD_OUT)/fip.elf $(BOARD_OUT)/efi.bin $(FLASH_LAVA_DIR)/
	cd $(FLASH_LAVA_DIR) && for lun in $(FLASH_LAVA_LUNS); do { \
		echo '<?xml version="1.0" ?>'; \
		echo '<data>'; \
		for p in $(FLASH_LAVA_PARTS); do \
			set -- $$(echo $$p | tr : ' '); \
			[ $$1 = $$lun ] || continue; \
			[ $$(stat -c %s $$5) -le $$(($$4 * $(FLASH_SECTOR_SIZE))) ] || \
				{ echo "ERROR: $$5 does not fit in $$2" >&2; exit 1; }; \
			echo "  <program SECTOR_SIZE_IN_BYTES=\"$(FLASH_SECTOR_SIZE)\" file_sector_offset=\"0\" filename=\"$$5\" label=\"$$2\" num_partition_sectors=\"$$4\" physical_partition_number=\"$$1\" sparse=\"false\" start_sector=\"$$3\"/>"; \
		done; \
		echo '</data>'; \
	} > rawprogram$$lun.xml || exit 1; \
	printf '<?xml version="1.0" ?>\n<patches>\n</patches>\n' > patch$$lun.xml; done
	tar -czf $(FLASH_LAVA_TARBALL) -C $(FLASH_LAVA_DIR) .
	@echo "LAVA flash tarball: $(FLASH_LAVA_TARBALL)"

################################################################################
# flash-lava-test (qcom/lava/flash-lava-test.mk): the job rebuilds the UKI
# from these ingredients with the LAVA test overlay in the initramfs. With no
# bootaa64.efi ingredient, the rebuilt UKI is also the fallback boot entry,
# as in efi.bin.
################################################################################
LAVA_QDL_STORAGE        = $(FLASH_STORAGE)
LAVA_QDL_RAWPROGRAM     = $(foreach l,$(FLASH_LAVA_LUNS),rawprogram$(l).xml)
LAVA_QDL_PATCH          = $(foreach l,$(FLASH_LAVA_LUNS),patch$(l).xml)
LAVA_TEST_FLASH_TARGET  = flash-lava-package
LAVA_TEST_UKI_TARGET    = efi
LAVA_TEST_FLASH_TARBALL = $(FLASH_LAVA_TARBALL)
LAVA_TEST_UKI_IMAGE     = $(LINUX_IMAGE)
LAVA_TEST_UKI_DTB       = $(LINUX_DTB)
LAVA_TEST_UKI_STUB      = $(UKI_STUB)
LAVA_TEST_UKI_INITRAMFS = $(BR_INITRAMFS)
LAVA_TEST_UKI_BOOTAA64  =
LAVA_TEST_UKI_CMDLINE   = $(LINUX_CMDLINE)
LAVA_TEST_JOB_ARGS     += --firehose $(FIREHOSE_NAME) --efi-size $(EFI_BIN_SIZE)

include qcom/lava/flash-lava-test.mk
