#!/system/bin/sh
# Kernel-version-agnostic, read-only Wi-Fi module bring-up for sapphire/sapphiren (SM6225).
# Loads matching WLAN modules from the installed ROM's vendor_dlkm/vendor first
# (works across MIUI 14 / HyperOS 5.15 / custom 6.x kernels), falling back to ramdisk.

LOG="/tmp/recovery.log"
log() {
    echo "I:aera-wifi: $*" >> "$LOG"
}

if [ -d /sys/class/net/wlan0 ]; then
    /system/bin/ifconfig wlan0 up 2>/dev/null || true
    setprop wifi.driver.ready true
    log "wlan0 already present"
    exit 0
fi

# Ensure firmware partition is mounted read-only for WLAN firmware blobs
SLOT="$(getprop ro.boot.slot_suffix)"
if [ ! -d /firmware/image ]; then
    mkdir -p /firmware
    mount -t vfat -o ro,shortname=lower,uid=1000,gid=1000,dmask=227,fmask=337,context=u:object_r:firmware_file:s0 \
        "/dev/block/bootdevice/by-name/modem${SLOT}" /firmware 2>/dev/null || true
fi

# Temporarily mount vendor_dlkm read-only if it is not already mounted
MOUNTED_VDLKM=0
VDLKM_DEV="/dev/block/bootdevice/by-name/vendor_dlkm${SLOT}"
[ -e "$VDLKM_DEV" ] || VDLKM_DEV="/dev/block/bootdevice/by-name/vendor_dlkm"
if [ ! -d /vendor_dlkm/lib/modules ] && [ -e "$VDLKM_DEV" ]; then
    mkdir -p /vendor_dlkm
    if mount -t erofs -o ro "$VDLKM_DEV" /vendor_dlkm 2>/dev/null || \
       mount -t ext4 -o ro "$VDLKM_DEV" /vendor_dlkm 2>/dev/null; then
        MOUNTED_VDLKM=1
        log "mounted $VDLKM_DEV on /vendor_dlkm read-only"
    fi
fi

load_from_dir() {
    local dir="$1"
    [ -d "$dir" ] || return 0
    for mod in rfkill.ko cfg80211.ko cnss_prealloc.ko cnss_utils.ko cnss_nl.ko \
               wlan_firmware_service.ko icnss2.ko qca_cld3_wlan.ko; do
        if [ -f "$dir/$mod" ]; then
            insmod "$dir/$mod" 2>/dev/null && log "loaded $dir/$mod"
        fi
    done
    # Support alternate QCA CLD3 driver filenames used by some custom kernels
    for extra in "$dir"/qca_cld3_*.ko "$dir"/wlan*.ko; do
        [ -f "$extra" ] || continue
        case "$extra" in
            */wlan_firmware_service.ko|*/rmnet_wlan.ko) continue ;;
        esac
        insmod "$extra" 2>/dev/null && log "loaded $extra"
    done
}

# Prefer ROM modules matching the running kernel version
KVER="$(uname -r)"
load_from_dir "/vendor_dlkm/lib/modules/${KVER}"
load_from_dir /vendor_dlkm/lib/modules
load_from_dir "/vendor/lib/modules/${KVER}"
load_from_dir /vendor/lib/modules
load_from_dir /vendor/lib/modules/1.1

# Notify icnss2/cnss2 drivers that firmware filesystem is ready
for fsnode in /sys/bus/platform/drivers/icnss2/*/fs_ready \
              /sys/bus/platform/drivers/cnss2/*/fs_ready; do
    if [ -e "$fsnode" ]; then
        echo 1 > "$fsnode" 2>/dev/null && log "triggered $fsnode"
    fi
done

# Wait up to 20s for wlan0 to appear
i=0
while [ "$i" -lt 20 ]; do
    if [ -d /sys/class/net/wlan0 ]; then
        /system/bin/ifconfig wlan0 up 2>/dev/null || true
        setprop wifi.driver.ready true
        log "wlan0 ready after ${i}s"
        break
    fi
    sleep 1
    i=$((i + 1))
done

if [ ! -d /sys/class/net/wlan0 ]; then
    log "wlan0 did not appear after 20s (kernel=$(uname -r))"
fi

if [ "$MOUNTED_VDLKM" = "1" ]; then
    umount /vendor_dlkm 2>/dev/null || true
fi

exit 0
