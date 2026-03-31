#!/usr/bin/env bash
set -Eeuo pipefail

# Shared functions for Canon CAPT install/uninstall scripts

log() {
  printf '\n==> %s\n' "$*"
}

die() {
  printf '\n[ERROR] %s\n' "$*" >&2
  exit 1
}

require_root() {
  [[ "${EUID}" -eq 0 ]] || die "Run this script as root: sudo bash $0"
}

systemd_unit_known() {
  local unit="$1"
  local load_state

  load_state="$(systemctl show -p LoadState --value "$unit" 2>/dev/null || true)"
  [[ "$load_state" != "" && "$load_state" != "not-found" ]]
}

restart_service_if_present() {
  local svc="$1"
  if systemd_unit_known "${svc}.service"; then
    systemctl restart "$svc"
  elif [[ -x "/etc/init.d/${svc}" ]]; then
    "/etc/init.d/${svc}" restart || true
  fi
}

stop_service_if_present() {
  local svc="$1"
  if systemd_unit_known "${svc}.service"; then
    systemctl stop "$svc" || true
  elif [[ -x "/etc/init.d/${svc}" ]]; then
    "/etc/init.d/${svc}" stop || true
  fi
}

stop_and_disable_unit_if_needed() {
  local unit="$1"

  if ! systemd_unit_known "$unit"; then
    return 0
  fi

  if systemctl is-enabled "$unit" >/dev/null 2>&1; then
    systemctl disable --now "$unit" || true
  else
    systemctl stop "$unit" 2>/dev/null || true
  fi
}

remove_unit_symlink_tails() {
  local unit="$1"

  rm -f "/etc/systemd/system/multi-user.target.wants/${unit}"
  rm -f "/etc/systemd/system/default.target.wants/${unit}"
  rm -f "/etc/systemd/system/printer.target.wants/${unit}"
  rm -f "/etc/systemd/system/sysinit.target.wants/${unit}"
}

package_is_installed() {
  local pkg="$1"
  dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null | grep -q '^install ok installed$'
}

purge_capt_packages() {
  log "Removing Canon CAPT packages"

  local pkgs=()

  if package_is_installed cndrvcups-capt; then
    pkgs+=("cndrvcups-capt")
  fi

  if package_is_installed cndrvcups-common; then
    pkgs+=("cndrvcups-common")
  fi

  if [[ ${#pkgs[@]} -gt 0 ]]; then
    apt-get remove --purge -y "${pkgs[@]}" || {
      log "WARNING: apt-get purge failed, trying with --fix-broken"
      apt-get install -f -y || true
      apt-get remove --purge -y "${pkgs[@]}" || {
        log "WARNING: Could not purge CAPT packages, they may need manual removal"
        return 0
      }
    }
  fi

  apt-get clean
}

clear_queue_jobs() {
  local queue_name="$1"
  if command -v cancel >/dev/null 2>&1; then
    cancel -a "$queue_name" 2>/dev/null || true
  fi
}

remove_duplicate_auto_queues() {
  local managed_queue_name="$1"
  log "Removing duplicate auto-created Canon USB queues"

  local line queue_name device_uri
  while IFS= read -r line; do
    queue_name="$(printf '%s\n' "$line" | sed -n 's/^device for \([^:]*\): .*$/\1/p')"
    device_uri="$(printf '%s\n' "$line" | sed -n 's/^device for [^:]*: \(.*\)$/\1/p')"

    [[ -n "${queue_name:-}" ]] || continue
    [[ "$queue_name" == "$managed_queue_name" ]] && continue

    case "$device_uri" in
      usb://Canon/LBP3010*|usb://Canon/LBP3018*|usb://Canon/LBP3050*|usb://Canon/LBP3010/LBP3018/LBP3050*)
        clear_queue_jobs "$queue_name"
        lpadmin -x "$queue_name" || true
        ;;
    esac
  done < <(lpstat -v 2>/dev/null || true)
}

detect_single_printer_device_path() {
  local candidates=()
  local dev

  shopt -s nullglob
  for dev in /dev/usb/lp* /dev/lp*; do
    [[ -e "$dev" ]] && candidates+=("$dev")
  done
  shopt -u nullglob

  if [[ "${#candidates[@]}" -eq 0 ]]; then
    die "No printer device path was found. Connect and power on the printer, then retry."
  fi

  if [[ "${#candidates[@]}" -gt 1 ]]; then
    printf '\nMultiple printer device nodes were found:\n' >&2
    printf '  %s\n' "${candidates[@]}" >&2
    die "Refusing to guess the correct device path."
  fi

  printf '%s\n' "${candidates[0]}"
}

verify_archive_layout() {
  local root_dir="$1"
  local arch="$2"

  local base_dir="${root_dir}/linux-capt-drv-v271-uken"
  [[ -d "$base_dir" ]] || die "Unexpected driver archive layout: ${base_dir} was not found"

  case "$arch" in
    amd64)
      DRIVER_DEB_DIR="${base_dir}/64-bit_Driver/Debian"
      ;;
    i386)
      DRIVER_DEB_DIR="${base_dir}/32-bit_Driver/Debian"
      ;;
    *)
      die "Unsupported architecture: ${arch}"
      ;;
  esac

  [[ -d "$DRIVER_DEB_DIR" ]] || die "Driver package directory not found: ${DRIVER_DEB_DIR}"
}
