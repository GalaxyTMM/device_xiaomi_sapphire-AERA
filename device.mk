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
# Use standard AOSP/HIDL boot@1.2-impl (misc BCB-based; no raw UFS Boot LUN switching)
PRODUCT_PACKAGES += \
    android.hardware.boot@1.2-impl.recovery \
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

# API (Redmi Note 13 4G shipped with Android 13 / API 33)
PRODUCT_SHIPPING_API_LEVEL  := 33
BOARD_SHIPPING_API_LEVEL    := 33
PRODUCT_TARGET_VNDK_VERSION := 33

# Kernel is excluded from recovery.img (lives in boot), so skip VINTF kernel config extraction
PRODUCT_OTA_ENFORCE_VINTF_KERNEL_REQUIREMENTS := false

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
    $(DEVICE_PATH)

# AERA-specific settings
$(call inherit-product, $(LOCAL_PATH)/aera_sapphire.mk)
