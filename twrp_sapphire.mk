#
# Copyright (C) 2023-2026 The Android Open Source Project
# Copyright (C) 2026 AERA Recovery Project (port for sapphire)
#
# SPDX-License-Identifier: Apache-2.0
#

# Inherit from core configurations
$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit_only.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/base.mk)

# Inherit from AERA/TWRP common configuration (before device.mk so
# common.mk's PRODUCT_EXTRA_RECOVERY_KEYS := does not overwrite ours)
$(call inherit-product, vendor/twrp/config/common.mk)

# Inherit from device configuration
$(call inherit-product, device/xiaomi/sapphire/device.mk)

# Device identifier
PRODUCT_DEVICE := sapphire
PRODUCT_NAME := twrp_sapphire
PRODUCT_BRAND := Xiaomi
PRODUCT_MODEL := Redmi Note 13 4G
PRODUCT_MANUFACTURER := Xiaomi

PRODUCT_GMS_CLIENTID_BASE := android-xiaomi

# Theme
AERA_STATUS_ICONS_ALIGN := center
