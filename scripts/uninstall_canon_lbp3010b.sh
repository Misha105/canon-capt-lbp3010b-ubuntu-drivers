#!/usr/bin/env bash
set -Eeuo pipefail

# Canon LBP3010/LBP3018/LBP3050 CAPT driver uninstaller
# Usage: sudo bash scripts/uninstall_canon_lbp3010b.sh

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/capt_common.sh
source "$SCRIPT_DIR/lib/capt_common.sh"

PRINTER_NAME="${PRINTER_NAME:-LBP3010}"
INSTALLED_COMMON_LIB="/usr/local/lib/canon-capt-common.sh"
BOOT_SERVICE_NAME="canon-capt-restore.service"
REPLUG_SERVICE_NAME="canon-capt-replug.service"
RESTORE_HELPER="/usr/local/sbin/canon-capt-restore"
BOOT_SERVICE_PATH="/etc/systemd/system/${BOOT_SERVICE_NAME}"
REPLUG_SERVICE_PATH="/etc/systemd/system/${REPLUG_SERVICE_NAME}"
SLEEP_HOOK_PATH="/usr/lib/systemd/system-sleep/canon-capt-restore"
UDEV_RULE_PATH="/etc/udev/rules.d/85-canon-capt-lbp3010.rules"
MODULES_LOAD_PATH="/etc/modules-load.d/canon-capt-usblp.conf"

remove_project_helpers() {
  log "Removing helper files created by this project"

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

main() {
  require_root

  log "Stopping CAPT"
  stop_service_if_present ccpd

  log "Removing the target queue"
  clear_queue_jobs "$PRINTER_NAME"
  lpadmin -x "$PRINTER_NAME" 2>/dev/null || true

  if command -v ccpdadmin >/dev/null 2>&1; then
    if ccpdadmin 2>/dev/null | grep -q "[[:space:]]${PRINTER_NAME}[[:space:]]"; then
      ccpdadmin -x "$PRINTER_NAME" || true
    fi
  fi

  remove_duplicate_auto_queues "$PRINTER_NAME"
  purge_capt_packages
  remove_project_helpers

  log "Done"
}

main "$@"
