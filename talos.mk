################################################################################
# talos.mk: build system for the Qualcomm QCS615 Ride (Talos)
#
# The open boot stack of qcom/board.mk: XBL loads TF-A BL2 from the tz
# partition into pIMEM and the FIP image from the uefi partition to DDR at
# 0x9fc00000; BL31 runs natively, without QTISECLIB. Linux runs at EL2 with
# the Talos EL2 overlay and starts the ADSP and CDSP through the OP-TEE PAS
# service. 'make help' lists the targets.
#
# The QCS615 takes RSA QTI signatures for the TZ image: tz-qti-sign needs a
# CASS capability that signs with the QSEE Attestation Root CA 2 key.
################################################################################
PLATFORM          = talos
BOARD_NAME        = Qualcomm QCS615 Ride (Talos)
OPTEE_OS_PLATFORM = qcom-talos
TF_A_PLAT         = qcs615_ride

FIP_LOAD_ADDR   = 0x9fc00000
FIP_MBN_VERSION = 6
FIP_MBN_TYPE    = aboot
UEFI_PART_SIZE  = 8388608

U_BOOT_CONFIGS     ?= qcom_defconfig tfa-optee.config qcs615-ride.config
U_BOOT_DEVICE_TREE ?= qcom/qcs615-ride

# The Adreno 612 and its RGMU.
LINUX_BOARD_CONFIGS = DRM_MSM QCS_GPUCC_615
LINUX_DT            = qcs615-ride-el2
LINUX_CMDLINE_EXTRA = qcom_scm.download_mode=1

QTI_SECURITY_PROFILE = talos_tz_security_profile.xml
QTI_SIGN_FLAGS       = --signature-format RSA-SHA256-KEY2048-PSS-EXP65537

# ADSP.VT.5.2.c6-00073-SM6150-1 and CDSP.VT.2.2.c4-00019-SM6150-1, the DSP
# images the lab's meta-qcom and Debian images run. The EL2 overlay turns
# the zap shader off, so its firmware is not installed.
DSP_FW_REV    ?= 3d352ef53349097f8d922f559c3ea96012c7ddd0
DSP_FW_DIR     = qcom/qcs615
DSP_FW_FILES   = adsp.mbn adspr.jsn adsps.jsn adspua.jsn cdsp.mbn cdspr.jsn
GPU_FW_FILES   = qcom/a630_sqe.fw qcom/a612_rgmu.bin
DSP_BIN_TAG   ?= 20260916
DSP_BIN_BOARD  = qcs615/Qualcomm/QCS615-RIDE
DSP_BIN_BUILDS = adsp:ADSP.VT.5.2.c6-00073-SM6150-1 cdsp:CDSP.VT.2.2.c4-00019-SM6150-1
DSP_BIN_CONF   = hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml
DSP_DT_MODEL   = Qualcomm Technologies, Inc. QCS615 Ride (IQ-615 Beta EVK)
DSP_PAIRS      = adsp.mbn:adsp cdsp.mbn:cdsp

BOOTBINARIES_RELEASE = QCS615 boot binaries 00142
FIREHOSE_NAME        = prog_firehose_ddr.elf
BOOTBINARIES_URL     = https://softwarecenter.qualcomm.com/nexus/generic/product/chip/tech-package/QCS615_bootbinaries.1.0/qcs615_bootbinaries.1.0-test-device-public/00142/QCS615_bootbinaries_00142.zip
BOOTBINARIES_SHA256  = 4704b117672ef778c4680522b753af00641e91fc2f7fb351d942559e09458352

# The QCS615 Ride UFS layout (qcom-ptool platforms/qcs615-ride/ufs).
FLASH_LAVA_BOOTCHAIN = \
	1:xbl_a:6:901:xbl.elf 1:xbl_config_a:907:128:xbl_config.elf \
	1:xbl_b:1035:901:xbl.elf 1:xbl_config_b:1936:128:xbl_config.elf \
	2:xbl_a:6:901:xbl.elf 2:xbl_config_a:907:128:xbl_config.elf \
	2:xbl_b:1035:901:xbl.elf 2:xbl_config_b:1936:128:xbl_config.elf \
	4:aop_a:6:128:aop.mbn 4:hyp_a:17542:2048:hypvm.mbn \
	4:devcfg_a:19590:32:devcfg_iot.mbn 4:qupfw_a:19622:20:qupv3fw.elf \
	4:uefisecapp_a:19642:512:uefi_sec.mbn 4:xbl_ramdump_a:22202:512:XblRamdump.elf \
	4:multiimgoem_a:23290:8:multi_image.mbn \
	4:aop_b:23370:128:aop.mbn 4:hyp_b:40906:2048:hypvm.mbn \
	4:devcfg_b:42954:32:devcfg_iot.mbn 4:qupfw_b:42986:20:qupv3fw.elf \
	4:uefisecapp_b:43006:512:uefi_sec.mbn 4:xbl_ramdump_b:45566:512:XblRamdump.elf \
	4:multiimgoem_b:46654:8:multi_image.mbn \
	4:toolsfv:57397:256:tools.fv
FLASH_LAVA_IMAGES = \
	4:tz_a:134:1024:tz.mbn 4:uefi_a:20154:2048:fip.elf \
	4:tz_b:23498:1024:tz.mbn 4:uefi_b:43518:2048:fip.elf \
	0:efi:6:131072:efi.bin
FLASH_LAVA_LUNS = 0 1 2 4

LAVA_DEVICE_TYPE = qcs615-ride

include qcom/board.mk
