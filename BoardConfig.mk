#
# Copyright (C) 2023-2026 The Android Open Source Project
# Copyright (C) 2026 AERA Recovery Project (port for sapphire)
#
# SPDX-License-Identifier: Apache-2.0
#

DEVICE_PATH := device/xiaomi/sapphire

# Allow for building with minimal manifest
ALLOW_MISSING_DEPENDENCIES := true
BUILD_BROKEN_USES_NETWORK := true
BUILD_BROKEN_DUP_RULES := true
BUILD_BROKEN_ELF_PREBUILT_PRODUCT_COPY_FILES := true
BUILD_BROKEN_MISSING_REQUIRED_MODULES := true
BUILD_BROKEN_NINJA_USES_ENV_VARS += RTIC_MPGEN
BUILD_BROKEN_PLUGIN_VALIDATION := soong-libaosprecovery_defaults soong-libguitwrp_defaults soong-libminuitwrp_defaults soong-vold_defaults

# Architecture (64-bit only — matches twrp_sapphire.mk core_64_bit_only.mk and all prebuilt ELFs;
# avoids doubling Soong analysis memory on 16GB CI runners)
TARGET_ARCH                := arm64
TARGET_ARCH_VARIANT        := armv8-a
TARGET_CPU_ABI             := arm64-v8a
TARGET_CPU_ABI2            :=
TARGET_CPU_VARIANT         := cortex-a73
TARGET_CPU_VARIANT_RUNTIME := cortex-a73

# Bootloader
TARGET_NO_BOOTLOADER := true
TARGET_USES_UEFI     := true

# Platform
TARGET_BOARD_PLATFORM     := bengal
TARGET_BOARD_PLATFORM_GPU := qcom-adreno610
QCOM_BOARD_PLATFORMS      += bengal
BOARD_USES_QCOM_HARDWARE  := true

# Kernel
BOARD_KERNEL_PAGESIZE       := 4096
TARGET_KERNEL_ARCH          := arm64
TARGET_KERNEL_HEADER_ARCH   := arm64
BOARD_KERNEL_IMAGE_NAME     := Image
BOARD_BOOT_HEADER_VERSION   := 4
TARGET_KERNEL_CLANG_COMPILE := true
# Empty kernel image (kernel lives in boot/vendor_boot)
TARGET_PREBUILT_KERNEL      := /dev/null
BOARD_MKBOOTIMG_ARGS        += --header_version $(BOARD_BOOT_HEADER_VERSION)
BOARD_MKBOOTIMG_ARGS        += --pagesize $(BOARD_KERNEL_PAGESIZE)

# GSI && GKI
BOARD_USES_GENERIC_KERNEL_IMAGE          := true
BOARD_MOVE_GSI_AVB_KEYS_TO_VENDOR_BOOT   := true
BOARD_EXCLUDE_KERNEL_FROM_RECOVERY_IMAGE := true

# Despite being VA/B device, there is a dedicated recovery partition
BOARD_USES_RECOVERY_AS_BOOT :=
BOARD_MOVE_RECOVERY_RESOURCES_TO_VENDOR_BOOT :=

# Use LZ4 Ramdisk compression instead of GZIP
BOARD_RAMDISK_USE_LZ4 := true

# Power
ENABLE_CPUSETS    := true
ENABLE_SCHEDBOOST := true

# Version / Anti-rollback bypass for decryption
PLATFORM_VERSION             := 99.87.36
PLATFORM_VERSION_LAST_STABLE := $(PLATFORM_VERSION)
PLATFORM_SECURITY_PATCH      := 2099-12-31
VENDOR_SECURITY_PATCH        := $(PLATFORM_SECURITY_PATCH)
BOOT_SECURITY_PATCH          := $(PLATFORM_SECURITY_PATCH)

# Verified Boot
BOARD_AVB_ENABLE := true
BOARD_AVB_VBMETA_SYSTEM := system
BOARD_AVB_VBMETA_SYSTEM_KEY_PATH := external/avb/test/data/testkey_rsa2048.pem
BOARD_AVB_VBMETA_SYSTEM_ALGORITHM := SHA256_RSA2048
BOARD_AVB_VBMETA_SYSTEM_ROLLBACK_INDEX := $(PLATFORM_SECURITY_PATCH_TIMESTAMP)
BOARD_AVB_VBMETA_SYSTEM_ROLLBACK_INDEX_LOCATION := 1

# Partitions
BOARD_FLASH_BLOCK_SIZE                := 262144
BOARD_RECOVERYIMAGE_PARTITION_SIZE    := 104857600
BOARD_DTBOIMG_PARTITION_SIZE          := 25165824
BOARD_BOOTIMAGE_PARTITION_SIZE        := 134217728
BOARD_INIT_BOOT_IMAGE_PARTITION_SIZE  := 8388608
BOARD_VENDOR_BOOTIMAGE_PARTITION_SIZE := 100663296

BOARD_USES_METADATA_PARTITION := true
BOARD_USES_VENDOR_DLKMIMAGE   := true
BOARD_USES_SYSTEM_DLKMIMAGE   := true
BOARD_USES_SYSTEM_EXTIMAGE    := true
BOARD_ROOT_EXTRA_FOLDERS      := firmware persist

# Dynamic Partitions
BOARD_SUPER_PARTITION_SIZE        := 9653190656
BOARD_SUPER_PARTITION_GROUPS      := qti_dynamic_partitions
BOARD_QTI_DYNAMIC_PARTITIONS_SIZE := 9648996352
BOARD_QTI_DYNAMIC_PARTITIONS_PARTITION_LIST += \
    system \
    system_ext \
    product \
    vendor \
    vendor_dlkm \
    system_dlkm \
    odm

BOARD_PARTITION_LIST := $(call to-upper, $(BOARD_QTI_DYNAMIC_PARTITIONS_PARTITION_LIST))
$(foreach p, $(BOARD_PARTITION_LIST), $(eval BOARD_$(p)IMAGE_FILE_SYSTEM_TYPE := erofs))
$(foreach p, $(BOARD_PARTITION_LIST), $(eval TARGET_COPY_OUT_$(p) := $(call to-lower, $(p))))

# Filesystems
TARGET_USERIMAGES_USE_EXT4 := true
TARGET_USERIMAGES_USE_F2FS := true
TARGET_USES_MKE2FS         := true
RECOVERY_SDCARD_ON_DATA    := true

# Workaround for error copying vendor files to recovery ramdisk (overrides erofs above)
BOARD_VENDORIMAGE_FILE_SYSTEM_TYPE := ext4

# System Properties
TARGET_SYSTEM_PROP := $(DEVICE_PATH)/system.prop

# Recovery
TARGET_RECOVERY_PIXEL_FORMAT := RGBX_8888
TARGET_RECOVERY_FSTAB        := $(DEVICE_PATH)/recovery/root/system/etc/recovery.fstab
TARGET_RECOVERY_QCOM_RTC_FIX := true
TARGET_USES_LOGD             := true

# Crypto / FBE
BOARD_USES_QCOM_FBE_DECRYPTION    := true
AERA_INCLUDE_CRYPTO               := true
AERA_INCLUDE_CRYPTO_FBE           := true
AERA_INCLUDE_FBE_METADATA_DECRYPT := true

# AERA / Recovery Configuration (evaluated by aera_config.mk & aera_soong_config.mk)
AERA_THEME                := portrait_hdpi
AERA_UI_ADAPTIVE_RESOLUTION := true
AERA_NO_SCREEN_BLANK      := true
AERA_SCREEN_BLANK_ON_BOOT := true
AERA_DEFAULT_LANGUAGE     := en
AERA_EXTRA_LANGUAGES      := true
AERA_USE_TOOLBOX          := true
AERA_INCLUDE_NTFS_3G      := true
AERA_INCLUDE_RESETPROP    := true
AERA_INCLUDE_LIBRESETPROP := true
AERA_INCLUDE_LPDUMP       := true
AERA_INCLUDE_LPTOOLS      := true
AERA_INCLUDE_REPACKTOOLS  := true
AERA_MAX_BRIGHTNESS       := 2047
AERA_DEFAULT_BRIGHTNESS   := 1020
AERA_EXCLUDE_APEX         := true
AERA_INCLUDE_FASTBOOTD    := true
AERA_INCLUDE_LOGCAT       := true
AERA_FRAMERATE            := 60

# Blacklist Goodix fingerprint input in recovery
AERA_INPUT_BLACKLIST := "uinput-goodix"

AERA_CUSTOM_CPU_TEMP_PATH := "/sys/class/thermal/thermal_zone7/temp"
AERA_BRIGHTNESS_PATH      := "/sys/class/backlight/panel0-backlight/brightness"

# Vendor modules required for recovery (explicit display/touch softdeps; torch via leds-qti-flash instead of camera.ko)
AERA_LOAD_VENDOR_MODULES := "msm_drm.ko panel_event_notifier.ko xiaomi_touch_game.ko lct_tp.ko nopmi-chg.ko focaltech_ts_i2c.ko goodix_ts_9896.ko adsp_loader_dlkm.ko qti_battery_charger.ko leds-qti-flash.ko"

# Anti-EDL / Fastboot-safe defaults
AERA_ENABLE_EFISP          := 0
AERA_HAS_EDL_MODE          := false
AERA_NO_FASTBOOT_BOOT      := true
AERA_NO_REBOOT_BOOTLOADER  := false

AERA_BATTERY_SYSFS_WAIT_SECONDS          := 6
AERA_EXCLUDE_DEFAULT_USB_INIT            := true
AERA_USE_SERIALNO_PROPERTY_FOR_DEVICE_ID := true

AERA_SUPPORT_INPUT_AIDL_HAPTICS         := true
AERA_SUPPORT_INPUT_AIDL_HAPTICS_FIX_OFF := true
AERA_SUPPORT_INPUT_AIDL_HAPTICS_FQNAME  := "IVibrator/vibratorfeature"
