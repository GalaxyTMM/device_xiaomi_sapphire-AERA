#!/system/bin/sh
# On-demand read-only Qualcomm WLAN + GPU + Flashlight loader for SM6225 (sapphire).
PATH=/system/bin:/sbin
export PATH
LOG="/tmp/recovery.log"
WLOG="/data/recovery/AERA/logs/wifi-stack.log"
if [ -d /data/recovery/AERA/logs ]; then
    touch "$WLOG" 2>/dev/null || true
    chmod 0666 "$WLOG" 2>/dev/null || true
fi
log() {
    echo "I:aera-wifi: $*" >> "$LOG"
    if [ -d /data/recovery/AERA/logs ]; then
        echo "$(cut -d' ' -f1 /proc/uptime 2>/dev/null) $*" >> "$WLOG"
    fi
}

setup_ram_rfs() {
    mkdir -p /tmp/aera_rfs/rfs/msm/mpss /tmp/aera_rfs/rfs/msm/wpss \
             /tmp/aera_rfs/rfs/msm/adsp /tmp/aera_rfs/rfs/msm/cdsp \
             /tmp/aera_rfs/rfs/shared /tmp/aera_rfs/hlos_rfs/shared \
             /tmp/aera_rfs/tombstones/modem /tmp/aera_rfs/tombstones/wpss \
             /tmp/aera_rfs/tombstones/lpass /tmp/aera_rfs/tombstones/cdsp 2>/dev/null || true
    chmod -R 0777 /tmp/aera_rfs 2>/dev/null || true
    chmod 0755 /vendor /vendor/firmware_mnt /vendor/firmware 2>/dev/null || true
    for pair in mpss:modem wpss:wpss adsp:lpass cdsp:cdsp; do
        sub="${pair%%:*}"
        dumpdir="${pair##*:}"
        base="/vendor/rfs/msm/${sub}"
        mkdir -p "${base}/readonly/vendor" 2>/dev/null || true
        chmod 0755 /vendor/rfs /vendor/rfs/msm "${base}" "${base}/readonly" "${base}/readonly/vendor" 2>/dev/null || true
        ln -sfn /tmp/aera_rfs/hlos_rfs/shared "${base}/hlos" 2>/dev/null || true
        ln -sfn "/tmp/aera_rfs/tombstones/${dumpdir}" "${base}/ramdumps" 2>/dev/null || true
        ln -sfn "/tmp/aera_rfs/rfs/msm/${sub}" "${base}/readwrite" 2>/dev/null || true
        ln -sfn /tmp/aera_rfs/rfs/shared "${base}/shared" 2>/dev/null || true
        ln -sfn /vendor/firmware_mnt "${base}/readonly/firmware" 2>/dev/null || true
        ln -sfn /vendor/firmware "${base}/readonly/vendor/firmware" 2>/dev/null || true
        ln -sfn /vendor/firmware_mnt "${base}/readonly/vendor/firmware_mnt" 2>/dev/null || true
    done
    if ! grep -q " /mnt/vendor/persist " /proc/mounts 2>/dev/null; then
        mkdir -p /mnt/vendor/persist 2>/dev/null || true
        chmod 0755 /mnt /mnt/vendor /mnt/vendor/persist 2>/dev/null || true
        [ -e /mnt/vendor/persist/rfs ] || ln -s /tmp/aera_rfs/rfs /mnt/vendor/persist/rfs 2>/dev/null || true
        [ -e /mnt/vendor/persist/hlos_rfs ] || ln -s /tmp/aera_rfs/hlos_rfs /mnt/vendor/persist/hlos_rfs 2>/dev/null || true
    fi
    mkdir -p /data/vendor/tombstones/rfs 2>/dev/null || true
    chmod 0755 /data/vendor /data/vendor/tombstones /data/vendor/tombstones/rfs 2>/dev/null || true
    for d in modem wpss lpass cdsp; do
        [ -e "/data/vendor/tombstones/rfs/$d" ] || ln -s "/tmp/aera_rfs/tombstones/$d" "/data/vendor/tombstones/rfs/$d" 2>/dev/null || true
    done
}

setup_ram_rfs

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
log "=== START wlan-rmtfs-ro (kernel=$KVER, slot=$SLOT) ==="
log "cgroups: memcg=$(ls /dev/memcg/memory.memsw.limit_in_bytes 2>/dev/null || echo MISSING) cg2=$(ls /dev/cg2_bpf/cgroup.procs 2>/dev/null || echo MISSING) dma=$(ls -l /dev/dma_heap/system 2>/dev/null | cut -d' ' -f1)"

# 1) Mount modem partition read-only on /firmware and bind-mount RO on /vendor/firmware_mnt
mkdir -p /firmware 2>/dev/null || true
if [ ! -d /firmware/image ]; then
    if mount -t vfat -o ro,uid=0,gid=0,fmask=0133,dmask=0022 "$MODEM_DEV" /firmware 2>/dev/null; then
        log "mounted $MODEM_DEV -> /firmware (ro,uid=0)"
    elif mount -t vfat -o ro "$MODEM_DEV" /firmware 2>/dev/null; then
        log "mounted $MODEM_DEV -> /firmware (ro fallback)"
    else
        log "ERROR mount $MODEM_DEV -> /firmware failed"
    fi
fi
mkdir -p /vendor/firmware_mnt 2>/dev/null || true
if [ ! -d /vendor/firmware_mnt/image ] && [ -d /firmware/image ]; then
    if mount -o bind /firmware /vendor/firmware_mnt 2>/dev/null; then
        mount -o remount,bind,ro /vendor/firmware_mnt 2>/dev/null || true
        log "bind-mounted /firmware -> /vendor/firmware_mnt (ro)"
    else
        log "ERROR bind-mount /vendor/firmware_mnt failed"
    fi
fi
JSN_COUNT="$(ls /vendor/firmware_mnt/image/*.jsn 2>/dev/null | wc -l)"
log "firmware_mnt jsn_count=$JSN_COUNT uio=$(ls /dev/uio* 2>/dev/null | tr '\n' ' ')"
[ -d /firmware/image ] && echo /firmware/image > /sys/module/firmware_class/parameters/path 2>/dev/null || true

# 2) Ensure WCNSS_qcom_cfg.ini link + sockets dirs exist
if [ -f /vendor/etc/wifi/WCNSS_qcom_cfg.ini ] && [ ! -e /vendor/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini ]; then
    mkdir -p /vendor/firmware/wlan/qca_cld
    ln -sf /vendor/etc/wifi/WCNSS_qcom_cfg.ini /vendor/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini 2>/dev/null || true
fi
mkdir -p /data/vendor/wifi/sockets /data/vendor/wifi/wpa/sockets /tmp/recovery/sockets 2>/dev/null || true
chmod 0777 /tmp/recovery/sockets 2>/dev/null || true

# 3) Load ROM Wi-Fi modules BEFORE starting daemons
MOUNTED_VDLKM=0
VDLKM_DEV="/dev/block/bootdevice/by-name/vendor_dlkm${SLOT}"
[ -e "$VDLKM_DEV" ] || VDLKM_DEV="/dev/block/bootdevice/by-name/vendor_dlkm"
if [ ! -d /vendor_dlkm/lib/modules ] && [ -e "$VDLKM_DEV" ]; then
    mkdir -p /vendor_dlkm
    if mount -t erofs -o ro "$VDLKM_DEV" /vendor_dlkm 2>/dev/null || \
       mount -t ext4 -o ro "$VDLKM_DEV" /vendor_dlkm 2>/dev/null; then
        MOUNTED_VDLKM=1
        log "mounted $VDLKM_DEV -> /vendor_dlkm (ro)"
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
    else
        log "insmod failed $path: $err"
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

# 4) Start read-only Qualcomm daemons
start_svc() {
    local svc="$1"
    if [ "$(getprop init.svc.$svc)" != "running" ]; then
        setprop ctl.start "$svc" 2>/dev/null || log "ERROR ctl.start $svc"
        sleep 0.4
    fi
    log "svc $svc state=$(getprop init.svc.$svc) pid=$(getprop init.svc_debug_pid.$svc)"
}

start_svc aera-rmtfs-ro
start_svc aera-pd-mapper
start_svc aera-tftp-server
start_svc aera-pm-service
start_svc aera-pm-proxy
sleep 0.5
start_svc aera-cnss-daemon
sleep 1.0

# 5) Wait up to 8s for MSS running, then trigger wpss_boot=1
j=0
while [ "$j" -lt 8 ]; do
    [ "$(cat /sys/class/remoteproc/remoteproc2/state 2>/dev/null)" = "running" ] && break
    sleep 1
    j=$((j + 1))
done
ICNSS="/sys/devices/platform/soc/c800000.qcom,icnss"
if [ -d "$ICNSS" ]; then
    [ -w "$ICNSS/wlan_en_delay" ] && echo 1000 > "$ICNSS/wlan_en_delay" 2>/dev/null || true
    if [ ! -e /tmp/aera_wpss_requested ] && [ -w "$ICNSS/wpss_boot" ]; then
        : > /tmp/aera_wpss_requested
        echo 1 > "$ICNSS/wpss_boot" 2>/dev/null && log "triggered $ICNSS/wpss_boot" || log "wpss_boot write failed"
    fi
fi

# 6) Wait up to 30s for wlan0
i=0
while [ "$i" -lt 30 ]; do
    if [ -d /sys/class/net/wlan0 ]; then
        /system/bin/ifconfig wlan0 up 2>/dev/null || true
        setprop wifi.driver.ready true
        log "wlan0 READY after ${i}s!"
        break
    fi
    sleep 1
    i=$((i + 1))
done

# 7) Ensure Adreno 610 GPU module (msm_kgsl.ko) is loaded for AERA Browser WebKit (/dev/kgsl-3d0)
MOD_DIR=""
for d in "/vendor_dlkm/lib/modules/${KVER}" /vendor_dlkm/lib/modules "/vendor/lib/modules/${KVER}" /vendor/lib/modules; do
    if [ -f "$d/msm_kgsl.ko" ]; then
        MOD_DIR="$d"
        break
    fi
done
if [ ! -e /dev/kgsl-3d0 ] && [ -n "$MOD_DIR" ]; then
    for gmod in qcom_va_minidump.ko qcom-dcvs.ko mdt_loader.ko msm_performance.ko gpucc-khaje.ko msm_kgsl.ko; do
        if [ -f "$MOD_DIR/$gmod" ]; then
            try_insmod "$MOD_DIR/$gmod"
        elif [ "$gmod" = "gpucc-khaje.ko" ] && [ -f "/vendor/lib/modules/1.1/gpucc-khaje.ko" ]; then
            try_insmod "/vendor/lib/modules/1.1/gpucc-khaje.ko"
        fi
    done
    g=0
    while [ "$g" -lt 4 ] && [ ! -e /dev/kgsl-3d0 ]; do
        sleep 0.5
        g=$((g + 1))
    done
fi
if [ -e /dev/kgsl-3d0 ]; then
    chmod 0666 /dev/kgsl-3d0 2>/dev/null || true
    log "kgsl READY: $(cat /sys/class/kgsl/kgsl-3d0/gpu_model 2>/dev/null)"
fi

# 8) Load camera.ko (qcom,leds-back-gpio-flash) for /sys/class/leds/flashlight-back
if [ ! -e /sys/class/leds/flashlight-back/brightness ] && [ -n "$MOD_DIR" ]; then
    for fmod in cx_ipeak.ko leds-qti-flash.ko camera.ko; do
        [ -f "$MOD_DIR/$fmod" ] && try_insmod "$MOD_DIR/$fmod"
    done
    f=0
    while [ "$f" -lt 4 ] && [ ! -e /sys/class/leds/flashlight-back/brightness ]; do
        sleep 0.5
        f=$((f + 1))
    done
fi
if [ -e /sys/class/leds/flashlight-back/brightness ]; then
    chmod 0666 /sys/class/leds/flashlight-back/brightness 2>/dev/null || true
    log "flashlight READY: max=$(cat /sys/class/leds/flashlight-back/max_brightness 2>/dev/null)"
else
    log "ERROR /sys/class/leds/flashlight-back/brightness ABSENT"
    if command -v dmesg >/dev/null 2>&1; then
        dmesg | grep -v "type=1400 audit" | grep -iE 'flashlight|leds-back|camera|cx_ipeak' | tail -n 25 | while IFS= read -r ln; do
            log "fl-dmesg: $ln"
        done
    fi
fi

# UI smoothness: boost recovery UI priority and log active cpufreq/USB OTG status
for p in /sys/devices/system/cpu/cpufreq/policy*; do
    [ -w "$p/scaling_governor" ] && echo performance > "$p/scaling_governor" 2>/dev/null || true
done
RPID="$(pidof recovery 2>/dev/null)"
[ -n "$RPID" ] && renice -n -10 "$RPID" 2>/dev/null || true
for p in /sys/devices/system/cpu/cpufreq/policy*; do
    [ -d "$p" ] && log "cpufreq ${p##*/}: gov=$(cat $p/scaling_governor 2>/dev/null) min=$(cat $p/scaling_min_freq 2>/dev/null) max=$(cat $p/scaling_max_freq 2>/dev/null)"
done
log "usb-otg: mode=$(cat /sys/bus/platform/devices/4e00000.ssusb/mode 2>/dev/null) data=$(cat /sys/class/typec/port0/data_role 2>/dev/null) pwr=$(cat /sys/class/typec/port0/power_role 2>/dev/null) devs=$(ls /dev/block/sd[g-z]* 2>/dev/null | tr '\n' ' ')"
sync 2>/dev/null || true

if [ "$MOUNTED_VDLKM" = "1" ]; then
    umount /vendor_dlkm 2>/dev/null || true
fi
exit 0
