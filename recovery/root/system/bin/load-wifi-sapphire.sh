#!/system/bin/sh
# Kernel-version-agnostic, read-only Wi-Fi & firmware bring-up for sapphire/sapphiren (SM6225).
# Loads matching WLAN & subsystem modules from the installed ROM's vendor_dlkm/vendor first
# (works across MIUI 14 / HyperOS 5.15 / custom 6.x kernels), ensures /firmware/image is
# mounted read-only and visible to the kernel firmware loader, boots ADSP/MSS remoteprocs,
# and triggers icnss2 wpss_boot/fs_ready.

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

# Ensure firmware partition is mounted read-only at /firmware and linked at /vendor/firmware_mnt
SLOT="$(getprop ro.boot.slot_suffix)"
MODEM_DEV="/dev/block/bootdevice/by-name/modem${SLOT}"
[ -e "$MODEM_DEV" ] || MODEM_DEV="/dev/block/bootdevice/by-name/modem"
mkdir -p /firmware 2>/dev/null || true
if [ ! -e /firmware/image/modem.mdt ] && [ ! -e /firmware/image/adsp.mdt ]; then
    MERR="$(mount -t vfat -o ro,shortname=lower,uid=1000,gid=1000,dmask=227,fmask=337,context=u:object_r:firmware_file:s0 "$MODEM_DEV" /firmware 2>&1)"
    MRC=$?
    if [ "$MRC" -ne 0 ]; then
        log "mount vfat(full) $MODEM_DEV -> /firmware rc=$MRC err=$MERR"
        MERR2="$(mount -t vfat -o ro "$MODEM_DEV" /firmware 2>&1)"
        log "mount vfat(ro) $MODEM_DEV -> /firmware rc=$? err=$MERR2"
    else
        log "mounted $MODEM_DEV on /firmware read-only"
    fi
fi
if [ ! -e /vendor/firmware_mnt ]; then
    ln -sf /firmware /vendor/firmware_mnt 2>/dev/null || true
fi

# Point the kernel direct firmware loader straight at /firmware/image (avoids ueventd -2 races)
if [ -d /firmware/image ]; then
    echo /firmware/image > /sys/module/firmware_class/parameters/path 2>/dev/null || true
    log "fw_path=$(cat /sys/module/firmware_class/parameters/path 2>/dev/null) sample=$(ls /firmware/image 2>/dev/null | grep -iE 'adsp|modem|wlan|bdwlan' | head -n 15 | tr '\n' ' ')"
else
    log "WARN /firmware/image missing! mount=$(mount 2>/dev/null | grep -iE 'modem|firmware' | tr '\n' '; ') ls_fw=$(ls -la /firmware 2>&1 | tr '\n' ' ')"
fi

# Log flashlight sysfs state for quick diagnostics
log "diag leds: $(ls /sys/class/leds/ 2>&1 | tr '\n' ' ') | fb_max=$(cat /sys/class/leds/flashlight-back/max_brightness 2>&1)"

# Ensure WCNSS_qcom_cfg.ini is visible at /vendor/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini
if [ -f /vendor/etc/wifi/WCNSS_qcom_cfg.ini ] && [ ! -e /vendor/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini ]; then
    mkdir -p /vendor/firmware/wlan/qca_cld
    ln -sf /vendor/etc/wifi/WCNSS_qcom_cfg.ini /vendor/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini 2>/dev/null || true
fi

# Temporarily mount vendor_dlkm read-only if not already mounted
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

# Track module names already loaded so retries remain quiet
mod_loaded() {
    local m="${1%.ko}"
    [ -d "/sys/module/$m" ] && return 0
    local alt="$(echo "$m" | tr '-' '_')"
    [ -d "/sys/module/$alt" ] && return 0
    if [ "$m" = "qca_cld3_wlan" ] && [ -d /sys/module/wlan ]; then
        return 0
    fi
    return 1
}

try_insmod() {
    local path="$1"
    [ -f "$path" ] || return 1
    local base="${path##*/}"
    if mod_loaded "$base"; then
        return 0
    fi
    local err
    err="$(insmod "$path" 2>&1)"
    if [ $? -eq 0 ]; then
        log "loaded $path"
        return 0
    else
        log "insmod failed $path: $err"
        return 1
    fi
}

load_from_dir() {
    local dir="$1"
    [ -d "$dir" ] || return 0
    for mod in qcom_ramdump.ko qcom_pil_info.ko qcom_aoss.ko qcom_sysmon.ko \
               mdt_loader.ko qcom_q6v5.ko qcom_q6v5_pas.ko qrtr.ko qrtr_smd.ko \
               rfkill.ko cfg80211.ko cnss_prealloc.ko cnss_utils.ko cnss_nl.ko \
               wlan_firmware_service.ko icnss2.ko qca_cld3_wlan.ko; do
        try_insmod "$dir/$mod"
    done
    # Support alternate QCA CLD3 driver filenames used by some custom kernels
    for extra in "$dir"/qca_cld3_*.ko "$dir"/wlan*.ko; do
        [ -f "$extra" ] || continue
        case "$extra" in
            */wlan_firmware_service.ko|*/rmnet_wlan.ko) continue ;;
        esac
        try_insmod "$extra"
    done
}

# Prefer ROM modules matching the running kernel version
KVER="$(uname -r)"
log "starting bring-up (kernel=$KVER, slot=$SLOT)"
load_from_dir "/vendor_dlkm/lib/modules/${KVER}"
load_from_dir /vendor_dlkm/lib/modules
load_from_dir "/vendor/lib/modules/${KVER}"
load_from_dir /vendor/lib/modules
load_from_dir /vendor/lib/modules/1.1

# Ensure /firmware/image path is set before starting remoteprocs
[ -d /firmware/image ] && echo /firmware/image > /sys/module/firmware_class/parameters/path 2>/dev/null || true

# Start ADSP (battery/charger) and MSS/WPSS (Wi-Fi) remoteprocs if offline
for rp in /sys/class/remoteproc/remoteproc*; do
    [ -d "$rp" ] || continue
    rname="$(cat "$rp/name" 2>/dev/null)"
    rstate="$(cat "$rp/state" 2>/dev/null)"
    case "$rname" in
        *adsp*|*mss*|*wpss*)
            log "remoteproc $rp ($rname) state=$rstate"
            if [ "$rstate" = "offline" ]; then
                echo start > "$rp/state" 2>/dev/null && log "started $rname" || log "start failed $rname"
                sleep 1
            fi
            ;;
    esac
done

# Trigger SM6225 icnss2 wpss_boot and any fs_ready sysfs node
for node in /sys/bus/platform/drivers/icnss2/*/wpss_boot \
            /sys/devices/platform/soc/*.qcom,icnss/wpss_boot \
            /sys/bus/platform/drivers/icnss2/*/fs_ready \
            /sys/bus/platform/drivers/cnss2/*/fs_ready; do
    if [ -e "$node" ]; then
        echo 1 > "$node" 2>/dev/null && log "triggered $node"
    fi
done

# Wait up to 25s for wlan0 to appear
i=0
while [ "$i" -lt 25 ]; do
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
    log "wlan0 did not appear after 25s (kernel=$KVER)"
    log "diag remoteproc: $(for rp in /sys/class/remoteproc/remoteproc*; do [ -d "$rp" ] && echo -n "$(cat "$rp/name" 2>/dev/null)=$(cat "$rp/state" 2>/dev/null) "; done)"
    log "diag icnss_sysfs: $(ls /sys/bus/platform/drivers/icnss2/ 2>&1 | tr '\n' ' ')"
    log "diag modules: $(grep -E '^(wlan|qca_cld|icnss|cnss|cfg80211|qcom_q6v5|qcom_ramdump|qrtr)' /proc/modules 2>/dev/null | cut -d' ' -f1 | tr '\n' ' ')"
    if command -v dmesg >/dev/null 2>&1; then
        dmesg | grep -iE 'wlan|icnss|cnss|qca_cld|wcnss|cfg80211|remoteproc|q6v5|wpss|bdwlan|mss|vfat|modem\.mdt|adsp\.mdt' | tail -n 40 | while IFS= read -r line; do
            log "dmesg: $line"
        done
    fi
fi

if [ "$MOUNTED_VDLKM" = "1" ]; then
    umount /vendor_dlkm 2>/dev/null || true
fi

exit 0
