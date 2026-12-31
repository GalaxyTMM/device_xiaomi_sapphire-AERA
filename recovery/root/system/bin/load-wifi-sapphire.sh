#!/system/bin/sh
# On-demand, read-only, Anti-EDL-safe Wi-Fi bring-up for sapphire/sapphiren (SM6225).
# Runs ONLY when user turns Wi-Fi ON (nothing runs at boot).
#   1) Mount active-slot modem RO on /firmware and bind-mount RO on /vendor/firmware_mnt
#   2) Start read-only aera-pd-mapper (NO rmt_storage, NO EFS writes)
#   3) Load matching WLAN modules from ROM /vendor_dlkm or /vendor
#   4) Trigger icnss2 wpss_boot=1, and ONLY with aera-pd-mapper verified running,
#      start 6080000.remoteproc-mss if still offline (never touches ADSP).

PATH=/system/bin:/sbin
export PATH
LOG="/tmp/recovery.log"
WLOG="/data/recovery/AERA/logs/wifi-test.log"
log() {
    echo "I:aera-wifi: $*" >> "$LOG"
    [ -d /data/recovery/AERA/logs ] && echo "$(cat /proc/uptime 2>/dev/null | cut -d' ' -f1) $*" >> "$WLOG"
}

if [ -d /sys/class/net/wlan0 ]; then
    /system/bin/ifconfig wlan0 up 2>/dev/null || true
    setprop wifi.driver.ready true
    log "wlan0 already present"
    exit 0
fi

SLOT="$(getprop ro.boot.slot_suffix)"
MODEM_DEV="/dev/block/bootdevice/by-name/modem${SLOT}"
[ -e "$MODEM_DEV" ] || MODEM_DEV="/dev/block/bootdevice/by-name/modem"
KVER="$(uname -r)"
log "on-demand bring-up start (kernel=$KVER, slot=$SLOT)"

# 1) Mount modem partition read-only on /firmware
mkdir -p /firmware 2>/dev/null || true
if [ ! -d /firmware/image ]; then
    if mount -t vfat -o ro,uid=0,gid=0,fmask=0133,dmask=0022 "$MODEM_DEV" /firmware 2>/dev/null; then
        log "mounted $MODEM_DEV on /firmware (ro,uid=0)"
    elif mount -t vfat -o ro "$MODEM_DEV" /firmware 2>/dev/null; then
        log "mounted $MODEM_DEV on /firmware (ro fallback)"
    else
        log "ERROR: failed to mount $MODEM_DEV on /firmware"
    fi
fi

# Expose /vendor/firmware_mnt as a read-only bind mount for pd-mapper (*.jsn)
mkdir -p /vendor/firmware_mnt 2>/dev/null || true
if [ ! -d /vendor/firmware_mnt/image ] && [ -d /firmware/image ]; then
    if mount -o bind /firmware /vendor/firmware_mnt 2>/dev/null; then
        mount -o remount,bind,ro /vendor/firmware_mnt 2>/dev/null || true
        log "bind-mounted /firmware -> /vendor/firmware_mnt (ro)"
    else
        log "ERROR: failed to bind-mount /firmware -> /vendor/firmware_mnt"
    fi
fi

JSN_COUNT="$(ls /vendor/firmware_mnt/image/*.jsn 2>/dev/null | wc -l)"
log "firmware_mnt image jsn_count=$JSN_COUNT"
[ -d /firmware/image ] && echo /firmware/image > /sys/module/firmware_class/parameters/path 2>/dev/null || true

# 2) Ensure WCNSS_qcom_cfg.ini link exists
if [ -f /vendor/etc/wifi/WCNSS_qcom_cfg.ini ] && [ ! -e /vendor/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini ]; then
    mkdir -p /vendor/firmware/wlan/qca_cld
    ln -sf /vendor/etc/wifi/WCNSS_qcom_cfg.ini /vendor/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini 2>/dev/null || true
fi

# 3) Start read-only aera-pd-mapper BEFORE loading/booting WLAN
if [ "$(getprop init.svc.aera-pd-mapper)" != "running" ]; then
    setprop ctl.start aera-pd-mapper 2>/dev/null || log "ERROR: ctl.start aera-pd-mapper failed"
    w=0
    while [ "$w" -lt 30 ]; do
        [ "$(getprop init.svc.aera-pd-mapper)" = "running" ] && break
        sleep 0.1
        w=$((w + 1))
    done
fi
sleep 0.3
PD_STATE="$(getprop init.svc.aera-pd-mapper)"
log "aera-pd-mapper state=$PD_STATE pid=$(getprop init.svc_debug_pid.aera-pd-mapper)"

# 4) Mount vendor_dlkm read-only temporarily to load kernel-matching WLAN modules
MOUNTED_VDLKM=0
VDLKM_DEV="/dev/block/bootdevice/by-name/vendor_dlkm${SLOT}"
[ -e "$VDLKM_DEV" ] || VDLKM_DEV="/dev/block/bootdevice/by-name/vendor_dlkm"
if [ ! -d /vendor_dlkm/lib/modules ] && [ -e "$VDLKM_DEV" ]; then
    mkdir -p /vendor_dlkm
    if mount -t erofs -o ro "$VDLKM_DEV" /vendor_dlkm 2>/dev/null || \
       mount -t ext4 -o ro "$VDLKM_DEV" /vendor_dlkm 2>/dev/null; then
        MOUNTED_VDLKM=1
        log "mounted $VDLKM_DEV on /vendor_dlkm (ro)"
    fi
fi

mod_loaded() {
    local m="${1%.ko}"
    [ -d "/sys/module/$m" ] && return 0
    local alt="$(echo "$m" | tr '-' '_')"
    [ -d "/sys/module/$alt" ] && return 0
    [ "$m" = "qca_cld3_wlan" ] && [ -d /sys/module/wlan ] && return 0
    return 1
}

try_insmod() {
    local path="$1"
    [ -f "$path" ] || return 1
    mod_loaded "${path##*/}" && return 0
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
    for extra in "$dir"/qca_cld3_*.ko "$dir"/wlan*.ko; do
        [ -f "$extra" ] || continue
        case "$extra" in
            */wlan_firmware_service.ko|*/rmnet_wlan.ko) continue ;;
        esac
        try_insmod "$extra"
    done
}

load_from_dir "/vendor_dlkm/lib/modules/${KVER}"
load_from_dir /vendor_dlkm/lib/modules
load_from_dir "/vendor/lib/modules/${KVER}"
load_from_dir /vendor/lib/modules
load_from_dir /vendor/lib/modules/1.1

# 5) Request icnss2 wpss_boot=1
ICNSS="/sys/devices/platform/soc/c800000.qcom,icnss"
if [ -d "$ICNSS" ]; then
    [ -w "$ICNSS/wlan_en_delay" ] && echo 1000 > "$ICNSS/wlan_en_delay" 2>/dev/null || true
    if [ ! -e /tmp/aera_wpss_requested ] && [ -w "$ICNSS/wpss_boot" ]; then
        : > /tmp/aera_wpss_requested
        echo 1 > "$ICNSS/wpss_boot" 2>/dev/null && log "triggered $ICNSS/wpss_boot" || log "wpss_boot write failed"
    fi
fi

sleep 2

# 6) If wlan0 still absent AND pd-mapper is verified running, start MSS remoteproc2 once
if [ ! -d /sys/class/net/wlan0 ] && [ "$PD_STATE" = "running" ] && [ ! -e /tmp/aera_mss_requested ]; then
    for rp in /sys/class/remoteproc/remoteproc*; do
        [ -d "$rp" ] || continue
        rname="$(cat "$rp/name" 2>/dev/null)"
        rstate="$(cat "$rp/state" 2>/dev/null)"
        case "$rname" in
            *mss*)
                log "remoteproc $rp ($rname) state=$rstate"
                if [ "$rstate" = "offline" ]; then
                    : > /tmp/aera_mss_requested
                    sync 2>/dev/null || true
                    if echo start > "$rp/state" 2>/dev/null; then
                        log "started $rname with pd-mapper running"
                    else
                        log "ERROR: failed to start $rname"
                    fi
                fi
                ;;
        esac
    done
    # Re-nudge wpss_boot after MSS starts
    [ -w "$ICNSS/wpss_boot" ] && echo 1 > "$ICNSS/wpss_boot" 2>/dev/null && log "re-triggered wpss_boot"
fi

# 7) Wait up to 16s for wlan0
i=0
while [ "$i" -lt 16 ]; do
    if [ -d /sys/class/net/wlan0 ]; then
        /system/bin/ifconfig wlan0 up 2>/dev/null || true
        setprop wifi.driver.ready true
        log "wlan0 READY after ${i}s"
        break
    fi
    sleep 1
    i=$((i + 1))
done

if [ ! -d /sys/class/net/wlan0 ]; then
    log "wlan0 did not appear after 16s (pd-mapper=$(getprop init.svc.aera-pd-mapper), jsn=$JSN_COUNT)"
    log "diag remoteproc: $(for rp in /sys/class/remoteproc/remoteproc*; do [ -d "$rp" ] && echo -n "$(cat "$rp/name" 2>/dev/null)=$(cat "$rp/state" 2>/dev/null) "; done)"
    if command -v dmesg >/dev/null 2>&1; then
        dmesg | grep -iE 'pd-mapper|pd_mapper|wlan|icnss|cnss|wpss|qca_cld|bdwlan|modem\.mdt|qrtr|servreg|remoteproc2' | tail -n 35 | while IFS= read -r line; do
            log "dmesg: $line"
        done
    fi
fi

if [ "$MOUNTED_VDLKM" = "1" ]; then
    umount /vendor_dlkm 2>/dev/null || true
fi

exit 0
