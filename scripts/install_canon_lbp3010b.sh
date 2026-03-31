#!/usr/bin/env bash
set -Eeuo pipefail

# Canon LBP3010/LBP3018/LBP3050 CAPT driver installer
# USB device ID: 04a9:26da
# Driver version: CAPT v2.71
#
# Usage: sudo bash scripts/install_canon_lbp3010b.sh
#
# Environment overrides: PRINTER_NAME, PRINTER_PPD, DRIVER_URL, DRIVER_SHA256,
#                        CANON_USB_VENDOR, CANON_USB_PRODUCT

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/capt_common.sh
source "$SCRIPT_DIR/lib/capt_common.sh"

PRINTER_NAME="${PRINTER_NAME:-LBP3010}"
PRINTER_PPD="${PRINTER_PPD:-CNCUPSLBP3050CAPTK.ppd}"
DRIVER_URL="${DRIVER_URL:-https://gdlp01.c-wss.com/gds/6/0100004596/05/linux-capt-drv-v271-uken.tar.gz}"
DRIVER_SHA256="${DRIVER_SHA256:-}"
CANON_USB_VENDOR="${CANON_USB_VENDOR:-04a9}"
CANON_USB_PRODUCT="${CANON_USB_PRODUCT:-26da}"

WORKDIR="$(mktemp -d /tmp/canon-capt.XXXXXX)"
ARCH="$(dpkg --print-architecture)"

INSTALLED_COMMON_LIB="/usr/local/lib/canon-capt-common.sh"
RESTORE_HELPER="/usr/local/sbin/canon-capt-restore"
BOOT_SERVICE_NAME="canon-capt-restore.service"
BOOT_SERVICE_PATH="/etc/systemd/system/${BOOT_SERVICE_NAME}"
REPLUG_SERVICE_NAME="canon-capt-replug.service"
REPLUG_SERVICE_PATH="/etc/systemd/system/${REPLUG_SERVICE_NAME}"
SLEEP_HOOK_PATH=""
SYSTEMD_SLEEP_DIR=""
UDEV_RULE_PATH="/etc/udev/rules.d/85-canon-capt-lbp3010.rules"
MODULES_LOAD_PATH="/etc/modules-load.d/canon-capt-usblp.conf"

cleanup() {
  rm -rf "$WORKDIR"
}
trap cleanup EXIT

remove_project_helpers() {
  log "Removing helper files from previous versions of this project"

  stop_and_disable_unit_if_needed "$BOOT_SERVICE_NAME"
  stop_and_disable_unit_if_needed "$REPLUG_SERVICE_NAME"

  remove_unit_symlink_tails "$BOOT_SERVICE_NAME"
  remove_unit_symlink_tails "$REPLUG_SERVICE_NAME"

  rm -f "$RESTORE_HELPER"
  rm -f "$INSTALLED_COMMON_LIB"
  rm -f "$BOOT_SERVICE_PATH"
  rm -f "$REPLUG_SERVICE_PATH"
  rm -f "$SLEEP_HOOK_PATH"
  rm -f "$UDEV_RULE_PATH"
  rm -f "$MODULES_LOAD_PATH"

  systemctl daemon-reload || true
  systemctl reset-failed "$BOOT_SERVICE_NAME" "$REPLUG_SERVICE_NAME" 2>/dev/null || true
  udevadm control --reload-rules || true
}

clear_target_queue_jobs() {
  log "Clearing queued jobs for the target printer"
  clear_queue_jobs "$PRINTER_NAME"
}

remove_target_queue_and_registration() {
  log "Removing the target queue and CAPT registration"

  stop_service_if_present ccpd
  clear_target_queue_jobs

  if lpstat -p "$PRINTER_NAME" >/dev/null 2>&1; then
    lpadmin -x "$PRINTER_NAME" || true
  fi

  if command -v ccpdadmin >/dev/null 2>&1; then
    if ccpdadmin 2>/dev/null | grep -q "[[:space:]]${PRINTER_NAME}[[:space:]]"; then
      ccpdadmin -x "$PRINTER_NAME" || true
    fi
  fi
}

install_base_dependencies() {
  log "Installing required packages"

  apt-get update
  apt-get install -y \
    wget \
    tar \
    cups \
    cups-common \
    libc6 \
    libpopt0 \
    libxml2 \
    libstdc++6 \
    zlib1g \
    libglade2-0 \
    libcanberra-gtk-module

  if [[ "$ARCH" == "amd64" ]]; then
    dpkg --add-architecture i386
    apt-get update
    apt-get install -y \
      libc6:i386 \
      libpopt0:i386 \
      libxml2:i386 \
      libstdc++6:i386 \
      zlib1g:i386 \
      libcanberra-gtk-module:i386
  fi
}

verify_download_sha256_if_requested() {
  local archive_path="$1"

  if [[ -z "$DRIVER_SHA256" ]]; then
    return 0
  fi

  log "Verifying downloaded archive SHA-256"
  local actual_sha256
  actual_sha256="$(sha256sum "$archive_path" | awk '{print $1}')"
  [[ "$actual_sha256" == "$DRIVER_SHA256" ]] || die "SHA-256 mismatch for downloaded archive"
}

download_and_unpack_driver() {
  log "Downloading and unpacking Canon CAPT v2.71"

  cd "$WORKDIR"
  if ! wget --tries=3 --timeout=30 --retry-connrefused -O driver.tar.gz "$DRIVER_URL"; then
    die "Failed to download driver archive from $DRIVER_URL"
  fi

  # Verify the file is not empty and looks like a valid archive
  if [[ ! -s driver.tar.gz ]]; then
    die "Downloaded file is empty. The download may have failed."
  fi

  # Quick magic bytes check for gzip
  local magic
  magic="$(xxd -l 2 -p driver.tar.gz 2>/dev/null || true)"
  if [[ "$magic" != "1f8b" ]]; then
    die "Downloaded file does not appear to be a valid gzip archive"
  fi

  verify_download_sha256_if_requested "$WORKDIR/driver.tar.gz"
  tar -xpf driver.tar.gz
  verify_archive_layout "$WORKDIR" "$ARCH"
}

install_capt_packages() {
  log "Installing Canon CAPT packages"

  cd "$DRIVER_DEB_DIR"

  local common_pkg capt_pkg
  common_pkg="$(find . -maxdepth 1 -type f -name 'cndrvcups-common_*_*.deb' | head -n1)"
  capt_pkg="$(find . -maxdepth 1 -type f -name 'cndrvcups-capt_*_*.deb' | head -n1)"

  [[ -n "$common_pkg" ]] || die "cndrvcups-common package not found"
  [[ -n "$capt_pkg" ]] || die "cndrvcups-capt package not found"

  dpkg -i "$common_pkg" "$capt_pkg"
}

verify_captfilter_runtime_deps() {
  log "Checking captfilter runtime dependencies"

  if [[ -x /usr/bin/captfilter ]] && ldd /usr/bin/captfilter | grep -q 'not found'; then
    ldd /usr/bin/captfilter || true
    die "Unresolved dependencies detected for /usr/bin/captfilter"
  fi
}

load_usblp_now() {
  log "Loading usblp"

  modprobe usblp || true
  udevadm settle || true
}

persist_usblp_loading() {
  log "Persisting usblp loading"

  install -d /etc/modules-load.d
  cat > "$MODULES_LOAD_PATH" <<'USBLP'
usblp
USBLP
}

detect_printer_device_path() {
  DEVICE_PATH="$(detect_single_printer_device_path)"
  log "Detected device path: ${DEVICE_PATH}"
}

create_cups_queue() {
  log "Creating the CUPS queue"

  restart_service_if_present cups

  if ! lpinfo -m 2>/dev/null | grep -Fq "$PRINTER_PPD"; then
    die "Required PPD not found: $PRINTER_PPD"
  fi

  lpadmin -p "$PRINTER_NAME" \
    -m "$PRINTER_PPD" \
    -v 'ccp://localhost:59787' \
    -E
}

register_ccpd_device() {
  log "Registering the device in CAPT"

  if ccpdadmin 2>/dev/null | grep -q "[[:space:]]${PRINTER_NAME}[[:space:]]"; then
    ccpdadmin -x "$PRINTER_NAME" || true
  fi

  ccpdadmin -p "$PRINTER_NAME" -o "$DEVICE_PATH"
}

install_shared_common_library() {
  log "Installing the shared helper library"

  install -d /usr/local/lib
  install -m 755 "$SCRIPT_DIR/lib/capt_common.sh" "$INSTALLED_COMMON_LIB"
}

write_restore_helper() {
  log "Writing the restore helper"

  cat > "$RESTORE_HELPER" <<'HELPER'
#!/usr/bin/env bash
set -Eeuo pipefail

# shellcheck source=/usr/local/lib/canon-capt-common.sh
source /usr/local/lib/canon-capt-common.sh

PRINTER_NAME="${PRINTER_NAME:-LBP3010}"

modprobe usblp || true
udevadm settle || true
sleep 2

DEVICE_PATH="$(detect_single_printer_device_path || true)"
[[ -n "${DEVICE_PATH:-}" ]] || exit 0

remove_duplicate_auto_queues "$PRINTER_NAME"

if lpstat -p "$PRINTER_NAME" >/dev/null 2>&1; then
  if ccpdadmin 2>/dev/null | grep -q "[[:space:]]${PRINTER_NAME}[[:space:]]"; then
    ccpdadmin -x "$PRINTER_NAME" || true
  fi
  ccpdadmin -p "$PRINTER_NAME" -o "$DEVICE_PATH" || true
fi

systemctl restart cups 2>/dev/null || true
systemctl restart ccpd 2>/dev/null || true
exit 0
HELPER

  chmod 755 "$RESTORE_HELPER"
}

write_boot_service() {
  log "Writing the boot restore service"

  cat > "$BOOT_SERVICE_PATH" <<EOF2
[Unit]
Description=Restore Canon CAPT printer after boot
After=cups.service
Wants=cups.service

[Service]
Type=oneshot
Environment=PRINTER_NAME=${PRINTER_NAME}
ExecStart=${RESTORE_HELPER}

[Install]
WantedBy=multi-user.target
EOF2

  systemctl daemon-reload
  systemctl enable "$BOOT_SERVICE_NAME"
}

write_replug_service() {
  log "Writing the USB replug restore service"

  cat > "$REPLUG_SERVICE_PATH" <<EOF2
[Unit]
Description=Restore Canon CAPT printer after Canon USB add event
After=cups.service
Wants=cups.service

[Service]
Type=oneshot
Environment=PRINTER_NAME=${PRINTER_NAME}
ExecStart=${RESTORE_HELPER}
EOF2

  systemctl daemon-reload
}

detect_systemd_sleep_dir() {
  # Detect the correct systemd system-sleep directory
  if [[ -d /usr/lib/systemd/system-sleep ]]; then
    SYSTEMD_SLEEP_DIR="/usr/lib/systemd/system-sleep"
  elif [[ -d /etc/systemd/system-sleep ]]; then
    SYSTEMD_SLEEP_DIR="/etc/systemd/system-sleep"
  else
    # Fallback to the standard FHS path
    SYSTEMD_SLEEP_DIR="/usr/lib/systemd/system-sleep"
  fi
  SLEEP_HOOK_PATH="${SYSTEMD_SLEEP_DIR}/canon-capt-restore"
}

write_resume_hook() {
  log "Writing the resume hook"

  detect_systemd_sleep_dir
  install -d "$SYSTEMD_SLEEP_DIR"
  cat > "$SLEEP_HOOK_PATH" <<EOF2
#!/bin/sh
case "\$1" in
  post)
    PRINTER_NAME='${PRINTER_NAME}' ${RESTORE_HELPER} >/dev/null 2>&1 || true
    ;;
esac
EOF2
  chmod 755 "$SLEEP_HOOK_PATH"
}

write_udev_rule() {
  log "Writing the udev rule for Canon USB add events"

  cat > "$UDEV_RULE_PATH" <<EOF2
ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="${CANON_USB_VENDOR}", ATTR{idProduct}=="${CANON_USB_PRODUCT}", TAG+="systemd", ENV{SYSTEMD_WANTS}+="${REPLUG_SERVICE_NAME}"
EOF2

  udevadm control --reload-rules || true
}

wait_for_ccpd() {
  log "Waiting for ccpd to start"

  local max_wait=15
  local interval=1
  local elapsed=0
  local pid_count=0

  while [[ $elapsed -lt $max_wait ]]; do
    pid_count="$(pgrep -fc '/usr/sbin/ccpd' || true)"
    if [[ "${pid_count}" -ge 2 ]]; then
      return 0
    fi
    sleep "$interval"
    elapsed=$((elapsed + interval))
  done

  return 1
}

start_and_verify_ccpd() {
  log "Starting CAPT and verifying the daemon state"

  restart_service_if_present ccpd

  if ! wait_for_ccpd; then
    echo
    echo "----- ccpd status -----"
    if [[ -x /etc/init.d/ccpd ]]; then
      /etc/init.d/ccpd status || true
    else
      systemctl status ccpd --no-pager || true
    fi

    local pid_count
    pid_count="$(pgrep -fc '/usr/sbin/ccpd' || true)"

    echo
    echo "Detected ccpd processes: ${pid_count}"
    die "ccpd did not start correctly within the expected time"
  fi

  echo
  echo "----- ccpd status -----"
  if [[ -x /etc/init.d/ccpd ]]; then
    /etc/init.d/ccpd status || true
  else
    systemctl status ccpd --no-pager || true
  fi

  local pid_count
  pid_count="$(pgrep -fc '/usr/sbin/ccpd' || true)"

  echo
  echo "Detected ccpd processes: ${pid_count}"
}

final_report() {
  log "Final status"

  echo
  echo "CUPS queue:"
  lpstat -p "$PRINTER_NAME" || true

  echo
  echo "CAPT registration:"
  ccpdadmin || true

  echo
  echo "Detected device path: $DEVICE_PATH"
  echo "USB VID:PID: ${CANON_USB_VENDOR}:${CANON_USB_PRODUCT}"
  echo
  echo "Mandatory follow-up checks:"
  echo "  1) print a test page"
  echo "  2) verify printing after reboot"
  echo "  3) verify printing after suspend/resume"
  echo "  4) verify printing after power-cycling the printer"
}

main() {
  require_root
  remove_project_helpers
  remove_target_queue_and_registration
  remove_duplicate_auto_queues "$PRINTER_NAME"
  purge_capt_packages
  install_base_dependencies
  download_and_unpack_driver
  install_capt_packages
  verify_captfilter_runtime_deps
  load_usblp_now
  persist_usblp_loading
  detect_printer_device_path
  create_cups_queue
  register_ccpd_device
  install_shared_common_library
  write_restore_helper
  write_boot_service
  write_replug_service
  write_resume_hook
  write_udev_rule
  remove_duplicate_auto_queues "$PRINTER_NAME"
  start_and_verify_ccpd
  final_report
}

main "$@"
