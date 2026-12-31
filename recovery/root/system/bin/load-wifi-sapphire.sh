#!/system/bin/sh
# Safe, read-only Wi-Fi helper for sapphire/sapphiren (SM6225).
# Intentionally does NOT start remoteproc0 (adsp), remoteproc2 (mss), or wpss_boot:
# starting MSS in recovery without proprietary rmt_storage/pd-mapper/cnss-daemon causes
# a subsystem watchdog reboot after ~10-20s, and rmt_storage risks EFS partitions.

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

log "WLAN unavailable safely on SM6225 recovery without EFS-writing rmt_storage (kernel=$(uname -r))"
exit 0
