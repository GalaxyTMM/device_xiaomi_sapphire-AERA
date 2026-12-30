#
# Copyright (C) 2023-2026 The Android Open Source Project
# Copyright (C) 2026 AERA Recovery Project (port for sapphire)
#
# SPDX-License-Identifier: Apache-2.0
#

DEVICE_PATH := device/xiaomi/sapphire
LOCAL_PATH := $(DEVICE_PATH)

# Configure Virtual A/B (Android 16 compatible)
$(call inherit-product-if-exists, $(SRC_TARGET_DIR)/product/virtual_ab_ota/compression.mk)

# Enable updating of APEXes
$(call inherit-product-if-exists, $(SRC_TARGET_DIR)/product/updatable_apex.mk)

# Configure emulated_storage.mk
$(call inherit-product-if-exists, $(SRC_TARGET_DIR)/product/emulated_storage.mk)

# OTA Assert
TARGET_OTA_ASSERT_DEVICE := sapphire,sapphiren

# Boot control, Firmware
PRODUCT_PACKAGES += \
    android.hardware.boot@1.2-impl-qti.recovery \
    miui_prebuilt

# FastbootD support
PRODUCT_PACKAGES += \
    android.hardware.fastboot@1.1-impl-mock \
    fastbootd

# Partition tools
PRODUCT_PACKAGES += \
    lpflash \
    lpmake \
    lpunpack

# Update engine
PRODUCT_PACKAGES += \
    update_engine \
    update_engine_sideload \
    update_verifier

PRODUCT_PACKAGES_DEBUG += \
    update_engine_client

PRODUCT_PACKAGES += \
    otapreopt_script \
    checkpoint_gc

# API
PRODUCT_SHIPPING_API_LEVEL  := 31
BOARD_SHIPPING_API_LEVEL    := 31
PRODUCT_TARGET_VNDK_VERSION := 33

# Display Size & Density
TARGET_SCREEN_HEIGHT  := 2400
TARGET_SCREEN_DENSITY := 390
TARGET_SCREEN_WIDTH   := 1080

# Dynamic partitions
PRODUCT_USE_DYNAMIC_PARTITIONS := true
PRODUCT_BUILD_SUPER_PARTITION  := false

# Virtual A/B
AB_OTA_UPDATER := true
AB_OTA_PARTITIONS += \
    boot \
    dtbo \
    init_boot \
    odm \
    product \
    recovery \
    system \
    system_dlkm \
    system_ext \
    vbmeta \
    vbmeta_system \
    vendor \
    vendor_boot \
    vendor_dlkm

AB_OTA_POSTINSTALL_CONFIG += \
    RUN_POSTINSTALL_system=true \
    POSTINSTALL_PATH_system=system/bin/otapreopt_script \
    FILESYSTEM_TYPE_system=erofs \
    POSTINSTALL_OPTIONAL_system=true

AB_OTA_POSTINSTALL_CONFIG += \
    RUN_POSTINSTALL_vendor=true \
    POSTINSTALL_PATH_vendor=bin/checkpoint_gc \
    FILESYSTEM_TYPE_vendor=erofs \
    POSTINSTALL_OPTIONAL_vendor=true

PRODUCT_EXTRA_RECOVERY_KEYS += \
    vendor/recovery/security/miui

# Soong namespaces
PRODUCT_SOONG_NAMESPACES += \
    $(DEVICE_PATH) \
    vendor/qcom/opensource/commonsys-intf/display

# AERA / Recovery Configuration
AERA_THEME                := portrait_hdpi
AERA_DEFAULT_LANGUAGE     := en
AERA_USE_TOOLBOX          := true
AERA_INCLUDE_NTFS_3G      := true
AERA_INCLUDE_RESETPROP    := true
AERA_INCLUDE_LIBRESETPROP := true
AERA_INCLUDE_LPDUMP       := true
AERA_INCLUDE_LPTOOLS      := true
AERA_INCLUDE_REPACKTOOLS  := true
AERA_MAX_BRIGHTNESS       := 2047
AERA_DEFAULT_BRIGHTNESS   := 1020
AERA_EXTRA_LANGUAGES      := true
AERA_EXCLUDE_APEX         := true
AERA_INCLUDE_FASTBOOTD    := true
AERA_INCLUDE_LOGCAT       := true
AERA_INCLUDE_PYTHON       := true
AERA_FRAMERATE            := 60

# Blacklist Goodix fingerprint input in recovery
AERA_INPUT_BLACKLIST := "uinput-goodix"

AERA_CUSTOM_CPU_TEMP_PATH := "/sys/class/thermal/thermal_zone7/temp"
AERA_BRIGHTNESS_PATH      := "/sys/class/backlight/panel0-backlight/brightness"

# Vendor modules required for recovery
AERA_LOAD_VENDOR_MODULES := "focaltech_ts_i2c.ko goodix_ts_9896.ko adsp_loader_dlkm.ko qti_battery_charger.ko camera.ko"

AERA_BATTERY_SYSFS_WAIT_SECONDS := 6
AERA_EXCLUDE_DEFAULT_USB_INIT   := true
AERA_USE_SERIALNO_PROPERTY_FOR_DEVICE_ID := true

AERA_SUPPORT_INPUT_AIDL_HAPTICS := true
AERA_SUPPORT_INPUT_AIDL_HAPTICS_FIX_OFF := true
TW_SUPPORT_INPUT_AIDL_HAPTICS_FQNAME := "IVibrator/vibratorfeature"

# Crypto / FBE
AERA_INCLUDE_CRYPTO               := true
AERA_INCLUDE_CRYPTO_FBE           := true
AERA_INCLUDE_FBE_METADATA_DECRYPT := true
BOARD_USES_QCOM_FBE_DECRYPTION    := true
PLATFORM_VERSION                  := 99.87.36
PLATFORM_VERSION_LAST_STABLE      := $(PLATFORM_VERSION)

PLATFORM_SECURITY_PATCH := 2127-12-31
VENDOR_SECURITY_PATCH   := $(PLATFORM_SECURITY_PATCH)
BOOT_SECURITY_PATCH     := $(PLATFORM_SECURITY_PATCH)

# AERA-specific settings
$(call inherit-product, $(LOCAL_PATH)/aera_sapphire.mk)
