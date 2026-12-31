#!/system/bin/sh
# Safe, read-only Wi-Fi stub for sapphire/sapphiren (SM6225).
# Real-device testing proved that booting 6080000.remoteproc-mss in recovery without
# the full proprietary modem daemon stack (rmt_storage/tftp_server/pm-service/cnss-daemon)
# triggers a hard reboot — even with aera-pd-mapper running (jsn_count=6).
# Starting rmt_storage in recovery is NOT allowed under Anti-EDL rules because it writes
# directly to EFS partitions (modemst1/modemst2/fsg).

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

log "WLAN disabled safely on SM6225 recovery (avoids MSS reboot and EFS-writing rmt_storage)"
exit 0
