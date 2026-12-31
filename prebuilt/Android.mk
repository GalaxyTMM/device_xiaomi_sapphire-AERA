LOCAL_PATH := $(call my-dir)
include $(CLEAR_VARS)
    LOCAL_MODULE := miui_prebuilt
    LOCAL_MODULE_TAGS := optional
    LOCAL_MODULE_CLASS := ETC
    LOCAL_MODULE_PATH := $(TARGET_RECOVERY_ROOT_OUT)
    LOCAL_HOST_REQUIRED_MODULES := depmod
    LOCAL_POST_INSTALL_CMD += \
        mkdir -p $(TARGET_RECOVERY_ROOT_OUT)/vendor; \
        cp -rf $(LOCAL_PATH)/$(PRODUCT_DEVICE)/vendor $(TARGET_RECOVERY_ROOT_OUT)/; \
        chmod 0755 $(TARGET_RECOVERY_ROOT_OUT)/vendor/bin/hw/* 2>/dev/null || true; \
        mkdir -p $(TARGET_RECOVERY_ROOT_OUT)/vendor/firmware/wlan/qca_cld; \
        ln -sf /vendor/etc/wifi/WCNSS_qcom_cfg.ini $(TARGET_RECOVERY_ROOT_OUT)/vendor/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini; \
        ln -sf /firmware $(TARGET_RECOVERY_ROOT_OUT)/vendor/firmware_mnt; \
        mkdir -p $(TARGET_RECOVERY_ROOT_OUT)/system/lib64; \
        ln -sf android.hardware.vibrator-V1-ndk.so $(TARGET_RECOVERY_ROOT_OUT)/system/lib64/android.hardware.vibrator-V1-ndk_platform.so; \
        echo "Calling depmod on miui_prebuilt"; \
        $(DEPMOD) -b $(TARGET_RECOVERY_ROOT_OUT)/vendor 1.1;
include $(BUILD_PHONY_PACKAGE)
