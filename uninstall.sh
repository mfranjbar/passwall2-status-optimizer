#!/bin/sh
# Passwall2 Status Optimizer - transactional restore of the recorded original pair
set -eu
umask 077

STATUS_FILE='/usr/lib/lua/luci/view/passwall2/global/status.htm'
CONTROLLER_FILE='/usr/lib/lua/luci/controller/passwall2.lua'
BACKUP_ROOT='/root/backup/passwall2-status-optimizer'
ACTIVE_FILE="$BACKUP_ROOT/active-backup"
WORK=''
RESTORING=0
KEEP_WORK=0

info() { printf '[INFO] %s\n' "$*"; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

rollback() {
    [ "$RESTORING" -eq 1 ] || return 0
    printf '[WARN] Restore interrupted or failed; returning both files to their pre-uninstall state.\n' >&2
    ROLLBACK_OK=1
    if [ -f "$WORK/status.current" ]; then cp -p "$WORK/status.current" "$STATUS_FILE" || ROLLBACK_OK=0; else ROLLBACK_OK=0; fi
    if [ -f "$WORK/controller.current" ]; then cp -p "$WORK/controller.current" "$CONTROLLER_FILE" || ROLLBACK_OK=0; else ROLLBACK_OK=0; fi
    if [ "$ROLLBACK_OK" -eq 1 ]; then RESTORING=0; else KEEP_WORK=1; printf '[ERROR] Recovery copies retained in %s\n' "$WORK" >&2; fi
}
cleanup() {
    rollback
    if [ "$KEEP_WORK" -eq 0 ] && [ -n "$WORK" ]; then rm -rf "$WORK"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

[ "$(id -u)" = 0 ] || die 'Run as root.'
[ -f "$ACTIVE_FILE" ] && [ ! -L "$ACTIVE_FILE" ] && [ -s "$ACTIVE_FILE" ] || die 'No active installation backup record exists; refusing to guess.'
[ "$(awk 'END { print NR }' "$ACTIVE_FILE")" -eq 1 ] || die 'Backup record must contain exactly one line.'
IFS= read -r BACKUP < "$ACTIVE_FILE" || die 'Could not read the backup record.'
case "$BACKUP" in
    "$BACKUP_ROOT"/*) BACKUP_NAME=${BACKUP#"$BACKUP_ROOT"/} ;;
    *) die 'Backup record points outside the optimizer backup directory.' ;;
esac
case "$BACKUP_NAME" in
    *'/'*|''|.*) die 'Backup directory name is invalid.' ;;
    ????????-??????|????????-??????-[0-9]*) ;;
    *) die 'Backup directory name is not a valid timestamped backup.' ;;
esac
printf '%s\n' "$BACKUP_NAME" | grep -Eq '^[0-9]{8}-[0-9]{6}(-[0-9]+)?$' || die 'Backup directory name is not a valid timestamped backup.'
[ -d "$BACKUP_ROOT" ] && [ ! -L "$BACKUP_ROOT" ] || die 'Backup root is missing or is a symlink.'
[ "$BACKUP" = "$BACKUP_ROOT/$BACKUP_NAME" ] || die 'Backup path is not canonical.'
[ -d "$BACKUP" ] && [ ! -L "$BACKUP" ] || die 'Recorded backup directory is missing or is a symlink.'
[ -f "$BACKUP/status.htm.before" ] && [ ! -L "$BACKUP/status.htm.before" ] || die 'Original status.htm backup is missing or invalid.'
[ -f "$BACKUP/passwall2.lua.before" ] && [ ! -L "$BACKUP/passwall2.lua.before" ] || die 'Original controller backup is missing or invalid.'
[ -f "$STATUS_FILE" ] && [ ! -L "$STATUS_FILE" ] && [ -f "$CONTROLLER_FILE" ] && [ ! -L "$CONTROLLER_FILE" ] || die 'One or both Passwall2 target files are missing or are symlinks.'

WORK="$BACKUP_ROOT/restore.$$"
[ ! -e "$WORK" ] || die 'Restore work directory already exists.'
mkdir "$WORK"
cp -p "$STATUS_FILE" "$WORK/status.current"
cp -p "$CONTROLLER_FILE" "$WORK/controller.current"
cp -p "$BACKUP/status.htm.before" "$WORK/status.restore"
cp -p "$BACKUP/passwall2.lua.before" "$WORK/controller.restore"
cmp -s "$BACKUP/status.htm.before" "$WORK/status.restore" || die 'Status restore staging verification failed.'
cmp -s "$BACKUP/passwall2.lua.before" "$WORK/controller.restore" || die 'Controller restore staging verification failed.'

# Keep the active record until both restored files have passed verification.
RESTORING=1
cp -p "$WORK/status.restore" "$STATUS_FILE" || die 'Could not restore status.htm.'
cp -p "$WORK/controller.restore" "$CONTROLLER_FILE" || die 'Could not restore passwall2.lua.'
cmp -s "$STATUS_FILE" "$BACKUP/status.htm.before" || die 'Restored status.htm does not match the original.'
cmp -s "$CONTROLLER_FILE" "$BACKUP/passwall2.lua.before" || die 'Restored controller does not match the original.'
RESTORING=0
rm -f "$ACTIVE_FILE"
printf '[OK] Original status.htm and passwall2.lua restored exactly.\n'
info "Backup retained: $BACKUP"
info 'No services were restarted.'
