################################################################################
# pakala.mk: build system for the Qualcomm SM8750 (Pakala) MTP
#
# The open boot stack of qcom/board.mk: XBL loads TF-A BL2 from the tz
# partition into system IMEM (0x14693000, the stock TZ entry) and the FIP
# image from the uefi partition to DDR at 0xa7000000, the stock UEFI load
# address; BL31 runs natively, without QTISECLIB. Linux runs at EL2 with the
# SM8750 EL2 overlay and starts the ADSP and CDSP through the OP-TEE PAS
# service. 'make help' lists the targets.
#
# The SM8750 takes MBN v7 images: an ECDSA P-384 QTI signature bound to the
# SoC hardware version for the TZ image, and a qtestsign v7 test signature
# for the uefi image.
################################################################################
PLATFORM          = pakala
BOARD_NAME        = Qualcomm SM8750 (Pakala) MTP
OPTEE_OS_PLATFORM = qcom-pakala
TF_A_PLAT         = sm8750_mtp

FIP_LOAD_ADDR   = 0xa7000000
FIP_MBN_VERSION = 7
FIP_MBN_TYPE    = uefi
UEFI_PART_SIZE  = 5242880

U_BOOT_CONFIGS     ?= qcom_defconfig tfa-optee.config
U_BOOT_DEVICE_TREE ?= qcom/sm8750-mtp

# The Adreno 830.
LINUX_BOARD_CONFIGS = DRM_MSM SM_GPUCC_8750
LINUX_DT            = sm8750-mtp-el2

QTI_SECURITY_PROFILE = pakala_tz_security_profile.xml
QTI_SIGN_FLAGS       = --platform-binding SOC-HW-VER

# LPAIDSP.HT.1.2.c2-00021-PAKALA-1 and CDSP.HT.3.1-00889-PAKALA-1, with the
# sound card's AudioReach topology. linux-firmware has no QUPv3 firmware for
# the SM8750; with TF-A in place of the Qualcomm TZ, Linux loads it into the
# serial engines the ADSP shares, so it comes from BOOTBINARIES. No zap
# shader at EL2 (see the EL2 overlay).
DSP_FW_REV    ?= 8f9cd8ebb1633d4b631df8ebe35f143d858471ac
DSP_FW_DIR     = qcom/sm8750
DSP_FW_FILES   = adsp.mbn adsp_dtb.mbn adspr.jsn adsps.jsn adspua.jsn adspuo.jsn \
		 cdsp.mbn cdsp_dtb.mbn cdspr.jsn SM8750-MTP-tplg.bin
GPU_FW_FILES   = qcom/gen80000_sqe.fw qcom/gen80000_aqe.fw qcom/gen80000_gmu.bin
DSP_BOOTBINARIES_FILES = qupv3fw.elf
DSP_BIN_TAG   ?= 20260916
DSP_BIN_BOARD  = sm8750/Qualcomm/SM8750-MTP
DSP_BIN_BUILDS = adsp:LPAIDSP.HT.1.2.c2-00021-PAKALA-1 cdsp:CDSP.HT.3.1-00889-PAKALA-1
DSP_BIN_CONF   = hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml
DSP_DT_MODEL   = Qualcomm Technologies, Inc. SM8750 MTP
DSP_PAIRS      = adsp.mbn:adsp cdsp.mbn:cdsp

BOOTBINARIES_RELEASE = SM8750 boot binaries 00045
FIREHOSE_NAME        = xbl_s_devprg_ns.melf
BOOTBINARIES_URL     = https://softwarecenter.qualcomm.com/nexus/generic/product/chip/tech-package/SM8750_bootbinaries.1.0/sm8750_bootbinaries.1.0-test-device-public/00045/pakala_bootbinaries_00045.zip
BOOTBINARIES_SHA256  = 376818f0c41e2356cbd2225ba467671ddb81a75e9c87ce040721a29b30b308cc

# The SM8750 MTP UFS layout (qcom-ptool platforms/sm8750-mtp/ufs).
FLASH_LAVA_BOOTCHAIN = \
	1:xbl_a:6:896:xbl_s.melf 1:xbl_config_a:902:86:xbl_config.elf \
	2:xbl_b:6:896:xbl_s.melf 2:xbl_config_b:902:86:xbl_config.elf \
	4:aop_a:6:128:aop.mbn 4:aop_config_a:134:128:aop_devcfg.mbn \
	4:cpucp_a:326:256:cpucp.elf 4:cpucp_dtb_a:582:16:cpucp_dtbs.elf \
	4:devcfg_a:598:32:devcfg_rfcomm.mbn 4:hyp_a:17014:2048:hypvm.mbn \
	4:imagefv_a:19062:512:imagefv.elf 4:multiimgqti_a:19574:8:multi_image_qti.mbn \
	4:multiimgoem_a:19582:8:multi_image.mbn 4:pdp_a:19590:64:pdp.elf \
	4:pdp_cdb_a:19654:32:pdp_cdb.elf 4:qupfw_a:19686:20:qupv3fw.elf \
	4:shrm_a:19770:64:shrm.elf 4:soccp_dcd_a:19834:6:dcd.mbn \
	4:soccp_debug_a:19840:128:sdi.mbn 4:uefi_dtb_a:22528:512:uefi_dtbs.elf \
	4:uefisecapp_a:23040:512:uefi_sec.mbn 4:xbl_ramdump_a:23552:512:XblRamdump.elf \
	4:aop_b:24064:128:aop.mbn 4:aop_config_b:24192:128:aop_devcfg.mbn \
	4:cpucp_b:24384:256:cpucp.elf 4:cpucp_dtb_b:24640:16:cpucp_dtbs.elf \
	4:devcfg_b:24656:32:devcfg_rfcomm.mbn 4:hyp_b:41072:2048:hypvm.mbn \
	4:imagefv_b:43120:512:imagefv.elf 4:multiimgqti_b:43632:8:multi_image_qti.mbn \
	4:multiimgoem_b:43640:8:multi_image.mbn 4:pdp_b:43648:64:pdp.elf \
	4:pdp_cdb_b:43712:32:pdp_cdb.elf 4:qupfw_b:43744:20:qupv3fw.elf \
	4:shrm_b:43828:64:shrm.elf 4:soccp_dcd_b:43892:6:dcd.mbn \
	4:soccp_debug_b:43898:128:sdi.mbn 4:uefi_dtb_b:46586:512:uefi_dtbs.elf \
	4:uefisecapp_b:47098:512:uefi_sec.mbn 4:xbl_ramdump_b:47610:512:XblRamdump.elf \
	4:toolsfv:59899:256:tools.fv
FLASH_LAVA_IMAGES = \
	4:tz_a:19968:1280:tz.mbn 4:uefi_a:21248:1280:fip.elf \
	4:tz_b:44026:1280:tz.mbn 4:uefi_b:45306:1280:fip.elf \
	0:efi:6:131072:efi.bin
FLASH_LAVA_LUNS = 0 1 2 4

LAVA_DEVICE_TYPE = sm8750-mtp

include qcom/board.mk
