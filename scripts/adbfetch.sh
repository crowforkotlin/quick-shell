#!/usr/bin/env bash

set -euo pipefail

# Parse arguments
SERIAL=""

while [[ $# -gt 0 ]]; do
  case "$1" in
  -s | --serial)
    SERIAL="${2:?Missing device serial}"
    shift 2
    ;;
  -h | --help)
    echo "Usage: adbfetch.sh [-s SERIAL]"
    exit 0
    ;;
  *)
    echo "Unknown argument: $1"
    exit 1
    ;;
  esac
done

# Detect connected devices
mapfile -t DEVICES < <(
  adb devices | awk 'NR > 1 && $2 == "device" {print $1}'
)

if [[ -n "$SERIAL" ]]; then
  if ! printf '%s\n' "${DEVICES[@]}" | grep -Fxq "$SERIAL"; then
    echo "Error: Device not connected: $SERIAL"
    adb devices
    exit 1
  fi
elif [[ ${#DEVICES[@]} -eq 0 ]]; then
  echo "Error: No ADB devices connected."
  exit 1
elif [[ ${#DEVICES[@]} -eq 1 ]]; then
  SERIAL="${DEVICES[0]}"
else
  echo "Multiple ADB devices found:"
  select SERIAL in "${DEVICES[@]}"; do
    [[ -n "$SERIAL" ]] && break
    echo "Invalid selection."
  done
fi

ADB=(adb -s "$SERIAL" shell)

getprop() {
  "${ADB[@]}" getprop "$1" 2>/dev/null | tr -d '\r'
}

section() {
  printf '\n\033[1;36m━━━ %s ━━━\033[0m\n' "$1"
}

info() {
  printf '\033[1;32m%-20s\033[0m %s\n' "$1" "$2"
}

section "Device"
info "Serial" "$SERIAL"
info "Manufacturer" "$(getprop ro.product.manufacturer)"
info "Brand" "$(getprop ro.product.brand)"
info "Model" "$(getprop ro.product.model)"
info "Device" "$(getprop ro.product.device)"
info "Board" "$(getprop ro.product.board)"
info "Hardware" "$(getprop ro.hardware)"
info "Platform" "$(getprop ro.board.platform)"

section "Android"
info "Android" "$(getprop ro.build.version.release)"
info "SDK" "$(getprop ro.build.version.sdk)"
info "Build" "$(getprop ro.build.display.id)"
info "Fingerprint" "$(getprop ro.build.fingerprint)"
info "Security Patch" "$(getprop ro.build.version.security_patch)"
info "Kernel" "$("${ADB[@]}" uname -r | tr -d '\r')"

section "CPU"
"${ADB[@]}" cat /proc/cpuinfo |
  grep -m1 -E 'Hardware|model name|Processor' || true
info "Cores" "$("${ADB[@]}" nproc | tr -d '\r')"
info "ABI" "$(getprop ro.product.cpu.abilist)"

section "Memory"
"${ADB[@]}" cat /proc/meminfo |
  grep -E 'MemTotal|MemAvailable|MemFree|SwapTotal|SwapFree' || true

section "Storage"
"${ADB[@]}" df -h |
  grep -E 'Filesystem|/data|/system|/vendor' || true

section "Display"
info "Resolution" "$("${ADB[@]}" wm size | tr -d '\r')"
info "Density" "$("${ADB[@]}" wm density | tr -d '\r')"

section "Battery"
"${ADB[@]}" dumpsys battery |
  grep -E 'level:|status:|health:|temperature:|voltage:' || true

section "System"
info "Uptime" "$("${ADB[@]}" uptime | tr -d '\r')"
info "SELinux" "$("${ADB[@]}" getenforce 2>/dev/null | tr -d '\r')"
info "Boot Completed" "$(getprop sys.boot_completed)"

section "Finished"
