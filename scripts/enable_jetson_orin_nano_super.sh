#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Enable Jetson Orin Nano Developer Kit Super bootloader state from the Jetson.

Run this on the Jetson after Jetson Linux already boots and NVIDIA's Super
capsule is present locally. This is not a factory-firmware bridge updater.

Usage:
  sudo ./scripts/enable_jetson_orin_nano_super.sh --verify-only
  sudo ./scripts/enable_jetson_orin_nano_super.sh --yes [--reboot]
  sudo ./scripts/enable_jetson_orin_nano_super.sh --verify-only --set-maxn

Options:
  --verify-only       Print and log current state; do not stage a capsule.
  --yes               Confirm staging the Super QSPI capsule.
  --reboot            Reboot immediately after staging the capsule.
  --set-maxn          Set nvpmodel mode 2 after Super state is already active.
  --maxn-mode ID      Override the nvpmodel mode used by --set-maxn (default: 2).
  -h, --help          Show this help.

Expected target:
  NVIDIA Jetson Orin Nano Developer Kit, module P3767-0005.
EOF
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

warn() {
  echo "WARN: $*" >&2
}

log() {
  printf '\n## %s\n' "$*"
}

read_dt() {
  local path="$1"
  tr '\0' '\n' < "$path" 2>/dev/null || true
}

require_file() {
  local path="$1"
  [ -f "$path" ] || die "Missing required file: $path"
}

require_executable() {
  local path="$1"
  [ -x "$path" ] || die "Missing required executable: $path"
}

BOOT_CTRL="${BOOT_CTRL:-/etc/nv_boot_control.conf}"
CAPSULE="${CAPSULE:-/opt/ota_package/t23x/TEGRA_BL_3767_super.Cap}"
BOOTLOADER_CONFIG="${BOOTLOADER_CONFIG:-/opt/nvidia/l4t-bootloader-config/nv-l4t-bootloader-config.sh}"
CAPSULE_UPDATER="${CAPSULE_UPDATER:-/usr/sbin/nv_bootloader_capsule_updater.sh}"
NVP_SUPER_CONF="${NVP_SUPER_CONF:-/etc/nvpmodel/nvpmodel_p3767_0003_super.conf}"
LOG_ROOT="${LOG_ROOT:-/var/log/jetson-orin-nano-super}"

original_args=("$@")
want_reboot=0
want_set_maxn=0
verify_only=0
assume_yes=0
maxn_mode="${MAXN_MODE:-2}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --verify-only)
      verify_only=1
      ;;
    --yes)
      assume_yes=1
      ;;
    --reboot)
      want_reboot=1
      ;;
    --set-maxn)
      want_set_maxn=1
      ;;
    --maxn-mode)
      [ "$#" -ge 2 ] || die "--maxn-mode requires an ID"
      maxn_mode="$2"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac
  shift
done

if [ "$(id -u)" -ne 0 ]; then
  exec sudo -E bash "$0" "${original_args[@]}"
fi

case "$maxn_mode" in
  ''|*[!0-9]*)
    die "--maxn-mode must be a numeric nvpmodel mode ID"
    ;;
esac

mkdir -p "$LOG_ROOT"
LOGDIR="$LOG_ROOT/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$LOGDIR"

MODEL="$(read_dt /proc/device-tree/model)"
COMPATIBLE="$(read_dt /proc/device-tree/compatible)"
CHOSEN_IDS="$(read_dt /proc/device-tree/chosen/ids)"

is_super_now() {
  printf '%s\n' "$COMPATIBLE" | grep -Eq 'jetson-orin-nano-devkit-super|p3767-0005-super'
}

require_target() {
  [ -n "$MODEL" ] || die "Cannot read /proc/device-tree/model; this must run on Jetson Linux"
  printf '%s\n' "$MODEL" | grep -q 'Jetson Orin Nano' || die "Not a Jetson Orin Nano: $MODEL"
  printf '%s\n' "$CHOSEN_IDS" | grep -q '3767-0005' || die "Expected module P3767-0005, got: ${CHOSEN_IDS:-unknown}"
}

verify_state() {
  log "Basic"
  printf 'date=%s\n' "$(date -Is)"
  printf 'kernel=%s\n' "$(uname -a)"
  printf 'model=%s\n' "$MODEL"
  printf 'compatible=\n%s\n' "$COMPATIBLE"
  printf 'chosen_ids=\n%s\n' "$CHOSEN_IDS"
  cat /etc/nv_tegra_release 2>/dev/null || true

  log "Boot Control"
  cat "$BOOT_CTRL" 2>/dev/null || true

  log "Bootloader Slots"
  if command -v nvbootctrl >/dev/null 2>&1; then
    nvbootctrl dump-slots-info 2>&1 || true
  else
    warn "nvbootctrl not found"
  fi

  log "UEFI Spec Variables"
  for f in /sys/firmware/efi/efivars/TegraPlatformSpec-* \
           /sys/firmware/efi/efivars/TegraPlatformCompatSpec-*; do
    [ -e "$f" ] || continue
    printf '%s=' "$(basename "$f")"
    dd if="$f" bs=1 skip=4 status=none 2>/dev/null | tr -d '\0' || true
    printf '\n'
  done

  log "nvpmodel"
  ls -l /etc/nvpmodel.conf 2>/dev/null || true
  if command -v nvpmodel >/dev/null 2>&1; then
    nvpmodel -q 2>&1 || true
  else
    warn "nvpmodel not found"
  fi
  if [ -f /etc/nvpmodel.conf ]; then
    grep -nE '^< POWER_MODEL|POWER_MODEL ID|POWER_MODEL NAME' /etc/nvpmodel.conf 2>/dev/null || true
  fi

  log "Clock Limits"
  if [ -d /sys/kernel/debug ] && ! mountpoint -q /sys/kernel/debug; then
    mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null || true
  fi
  for p in /sys/devices/platform/*gpu*/devfreq/* /sys/kernel/debug/bpmp/debug/clk/emc; do
    [ -e "$p" ] || continue
    echo "-- $p"
    for f in cur_freq max_freq min_freq rate mrq_rate state; do
      [ -e "$p/$f" ] || continue
      printf '%s=' "$f"
      cat "$p/$f" 2>/dev/null || true
    done
  done

  if command -v jetson_clocks >/dev/null 2>&1; then
    log "jetson_clocks"
    jetson_clocks --show 2>&1 || true
  fi
}

to_super_spec() {
  local spec="$1"
  case "$spec" in
    *jetson-orin-nano-devkit-super-*)
      printf '%s\n' "$spec"
      ;;
    *jetson-orin-nano-devkit-*)
      printf '%s\n' "${spec/%jetson-orin-nano-devkit-/jetson-orin-nano-devkit-super-}"
      ;;
    *)
      die "Unexpected Jetson platform spec: $spec"
      ;;
  esac
}

confirm_staging() {
  [ "$assume_yes" -eq 1 ] && return 0

  cat <<EOF
This will modify $BOOT_CTRL and stage NVIDIA's Super QSPI capsule.

Do not remove power while the firmware update is running after reboot.
Logs and backups will be written to:
  $LOGDIR
EOF

  [ -t 0 ] || die "Refusing non-interactive staging without --yes"
  printf 'Type STAGE-SUPER to continue: '
  read -r answer
  [ "$answer" = "STAGE-SUPER" ] || die "Cancelled"
}

restore_boot_ctrl() {
  if [ -f "$LOGDIR/nv_boot_control.conf.before" ]; then
    warn "Restoring $BOOT_CTRL from backup because staging failed"
    install -m 0644 -o root -g root "$LOGDIR/nv_boot_control.conf.before" "$BOOT_CTRL" || true
  fi
}

stage_super_capsule() {
  require_file "$BOOT_CTRL"
  require_file "$CAPSULE"
  require_executable "$BOOTLOADER_CONFIG"
  require_executable "$CAPSULE_UPDATER"

  cp -a "$BOOT_CTRL" "$LOGDIR/nv_boot_control.conf.before"
  for f in /sys/firmware/efi/efivars/TegraPlatform*; do
    [ -e "$f" ] && cp "$f" "$LOGDIR/$(basename "$f").before.bin" 2>/dev/null || true
  done

  local old_tn old_cp new_tn new_cp
  old_tn="$(awk '$1=="TNSPEC"{print $2; exit}' "$BOOT_CTRL")"
  old_cp="$(awk '$1=="COMPATIBLE_SPEC"{print $2; exit}' "$BOOT_CTRL")"
  [ -n "$old_tn" ] || die "TNSPEC missing in $BOOT_CTRL"
  [ -n "$old_cp" ] || die "COMPATIBLE_SPEC missing in $BOOT_CTRL"

  new_tn="$(to_super_spec "$old_tn")"
  new_cp="$(to_super_spec "$old_cp")"

  {
    printf 'old_tnspec=%s\nnew_tnspec=%s\n' "$old_tn" "$new_tn"
    printf 'old_compatible=%s\nnew_compatible=%s\n' "$old_cp" "$new_cp"
  } | tee "$LOGDIR/spec-plan.txt"

  if [ "$old_tn" = "$new_tn" ] && [ "$old_cp" = "$new_cp" ]; then
    die "$BOOT_CTRL already contains Super specs but device tree does not report Super state"
  fi

  awk -v t="$new_tn" -v c="$new_cp" '
    $1=="TNSPEC" {print "TNSPEC " t; next}
    $1=="COMPATIBLE_SPEC" {print "COMPATIBLE_SPEC " c; next}
    {print}
  ' "$BOOT_CTRL" > "$LOGDIR/nv_boot_control.conf.super"

  diff -u "$BOOT_CTRL" "$LOGDIR/nv_boot_control.conf.super" > "$LOGDIR/nv_boot_control.conf.diff" || true
  install -m 0644 -o root -g root "$LOGDIR/nv_boot_control.conf.super" "$BOOT_CTRL"

  log "Update NVIDIA bootloader config"
  if ! "$BOOTLOADER_CONFIG" -l 2>&1 | tee "$LOGDIR/nv-l4t-bootloader-config.log"; then
    restore_boot_ctrl
    die "$BOOTLOADER_CONFIG failed"
  fi

  log "Stage Super QSPI capsule"
  if ! "$CAPSULE_UPDATER" -q "$CAPSULE" 2>&1 | tee "$LOGDIR/super-capsule.log"; then
    restore_boot_ctrl
    die "$CAPSULE_UPDATER failed"
  fi

  log "Staged EFI Files"
  find /boot/efi/EFI -maxdepth 3 -type f -printf '%p %s bytes\n' 2>/dev/null | sort || true

  sync
}

set_maxn_if_possible() {
  require_file "$NVP_SUPER_CONF"
  command -v nvpmodel >/dev/null 2>&1 || die "nvpmodel not found"
  nvpmodel -m "$maxn_mode"
  nvpmodel -q
}

require_target

if [ "$verify_only" -eq 1 ]; then
  verify_state | tee "$LOGDIR/verify-only.log"
  if [ "$want_set_maxn" -eq 1 ]; then
    if ! is_super_now; then
      die "Refusing --set-maxn because device tree does not report Super state yet"
    fi
    log "Set MAXN SUPER"
    set_maxn_if_possible | tee "$LOGDIR/set-maxn.log"
  fi
  echo "Logdir: $LOGDIR"
  exit 0
fi

if is_super_now; then
  log "Already Super"
  verify_state | tee "$LOGDIR/already-super.log"
  if [ "$want_set_maxn" -eq 1 ]; then
    log "Set MAXN SUPER"
    set_maxn_if_possible | tee "$LOGDIR/set-maxn.log"
  fi
  echo "Logdir: $LOGDIR"
  exit 0
fi

confirm_staging
stage_super_capsule | tee "$LOGDIR/stage.log"

cat <<EOF

Super capsule staged successfully.
Logdir: $LOGDIR

Required next step:
  sudo reboot

After reboot, verify with:
  sudo $0 --verify-only

To select MAXN SUPER after reboot:
  sudo $0 --verify-only --set-maxn
EOF

if [ "$want_reboot" -eq 1 ]; then
  echo "Rebooting now because --reboot was passed."
  reboot
fi
