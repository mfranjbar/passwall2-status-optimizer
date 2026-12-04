#!/bin/sh
# Passwall2 Status Optimizer - transactional two-file installer
set -eu
umask 077

STATUS_URL='https://raw.githubusercontent.com/iranopenwrt/auto/refs/heads/main/resources/status.htm'
STATUS_FILE='/usr/lib/lua/luci/view/passwall2/global/status.htm'
CONTROLLER_FILE='/usr/lib/lua/luci/controller/passwall2.lua'
BACKUP_ROOT='/root/backup/passwall2-status-optimizer'
ACTIVE_FILE="$BACKUP_ROOT/active-backup"
WORK=''
BACKUP=''
STATUS_STAGE=''
CONTROLLER_STAGE=''
CHANGED=0
ACTIVE_WRITTEN=0
ACTIVE_TMP=''

info() { printf '[INFO] %s\n' "$*"; }
ok() { printf '[OK] %s\n' "$*"; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

rollback() {
    [ "$CHANGED" -eq 1 ] || return 0
    printf '[WARN] Rolling back the two Passwall2 files.\n' >&2
    if [ -n "$BACKUP" ] && [ -f "$BACKUP/status.htm.before" ] && [ -f "$BACKUP/passwall2.lua.before" ]; then
        cp -p "$BACKUP/status.htm.before" "$STATUS_FILE" || printf '[ERROR] Could not restore status.htm automatically.\n' >&2
        cp -p "$BACKUP/passwall2.lua.before" "$CONTROLLER_FILE" || printf '[ERROR] Could not restore passwall2.lua automatically.\n' >&2
    fi
    if [ "$ACTIVE_WRITTEN" -eq 1 ]; then rm -f "$ACTIVE_FILE"; fi
    CHANGED=0
}
cleanup() {
    rollback
    [ -z "$STATUS_STAGE" ] || rm -f "$STATUS_STAGE"
    [ -z "$CONTROLLER_STAGE" ] || rm -f "$CONTROLLER_STAGE"
    [ -z "$ACTIVE_TMP" ] || rm -f "$ACTIVE_TMP"
    [ -z "$WORK" ] || rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

[ "$(id -u)" = 0 ] || die 'Run as root.'
[ -f /etc/openwrt_release ] || die 'This installer is intended for OpenWrt/ImmortalWrt.'
for cmd in wget sed grep cp cmp mkdir date mv rm awk; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
done
[ ! -e "$ACTIVE_FILE" ] && [ ! -L "$ACTIVE_FILE" ] || die 'An active installation is already recorded. Run the uninstaller before reinstalling; the original backup will not be overwritten.'
[ -f "$STATUS_FILE" ] && [ ! -L "$STATUS_FILE" ] || die "Passwall2 status page missing or is a symlink: $STATUS_FILE"
[ -f "$CONTROLLER_FILE" ] && [ ! -L "$CONTROLLER_FILE" ] || die "Passwall2 controller missing or is a symlink: $CONTROLLER_FILE"

# Require the exact upstream controller statement once; do not patch unknown versions.
[ "$(grep -Ec 'local result = luci\.sys\.exec\(.*curl' "$CONTROLLER_FILE" || true)" -eq 1 ] ||
    die 'Expected exactly one local result curl assignment in passwall2.lua.'

mkdir -p "$BACKUP_ROOT"
[ ! -L "$BACKUP_ROOT" ] || die 'Backup root must not be a symlink.'
WORK="$BACKUP_ROOT/work.$$"
[ ! -e "$WORK" ] || die 'Temporary work directory already exists.'
mkdir "$WORK"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$BACKUP_ROOT/$STAMP"
N=0
while [ -e "$BACKUP" ]; do N=$((N + 1)); BACKUP="$BACKUP_ROOT/$STAMP-$N"; done
mkdir "$BACKUP"
cp -p "$STATUS_FILE" "$BACKUP/status.htm.before"
cp -p "$CONTROLLER_FILE" "$BACKUP/passwall2.lua.before"
cmp -s "$STATUS_FILE" "$BACKUP/status.htm.before" || die 'status.htm backup verification failed.'
cmp -s "$CONTROLLER_FILE" "$BACKUP/passwall2.lua.before" || die 'controller backup verification failed.'
info "Verified original backup: $BACKUP"

# Build both replacement files off-line before touching either live file.
STATUS_STAGE="${STATUS_FILE}.pwso.$$"
CONTROLLER_STAGE="${CONTROLLER_FILE}.pwso.$$"
[ ! -e "$STATUS_STAGE" ] && [ ! -e "$CONTROLLER_STAGE" ] || die 'A staging file already exists.'
cp -p "$STATUS_FILE" "$STATUS_STAGE"
wget -q "$STATUS_URL" -O "$STATUS_STAGE" || die 'Could not download the upstream status template.'
cp -p "$CONTROLLER_FILE" "$CONTROLLER_STAGE"

# Replace only the one known curl assignment. Keep the upstream User-Agent and shell-quote URL.
CONTROLLER_LINE='local result = luci.sys.exec(string.format('\''curl --connect-timeout 3 %s -o /dev/null -I -sk -A "Mozilla/5.0" -w "%%{http_code}:%%{time_appconnect}" %s'\'', (url:find("youtube.com", 1, true) or url:find("x.com", 1, true) or url:find("twitter.com", 1, true)) and "--socks5-hostname 127.0.0.1:1070" or "", util.shellquote(url)))'
awk -v replacement="$CONTROLLER_LINE" '
    /local result = luci\.sys\.exec\(.*curl/ { count++; print replacement; next }
    { print }
    END { if (count != 1) exit 7 }
' "$CONTROLLER_STAGE" > "$WORK/controller.new" || die 'Controller replacement did not match exactly once.'
cat "$WORK/controller.new" > "$CONTROLLER_STAGE"

# Validate source checks and a single insertion point before editing the staged template.
grep -qF "check_connect('arvan', 'https://www.arvancloud.ir/fa')" "$STATUS_STAGE" || die 'Arvan source check missing.'
grep -qF "check_connect('youtube', 'https://www.youtube.com/')" "$STATUS_STAGE" || die 'YouTube source check missing.'
grep -qF "check_connect('twitter', 'https://x.com/')" "$STATUS_STAGE" || die 'X source check missing.'
[ "$(grep -Fc '//]]>' "$STATUS_STAGE")" -eq 1 ] || die 'Expected exactly one JavaScript closing marker.'
if grep -qF "check_connect('arvan','https://www.arvancloud.ir/fa')" "$STATUS_STAGE"; then
    die 'The upstream template already contains the optimizer block; refusing duplicate insertion.'
fi
sed -i "/^\/\/]]>$/i\\
                setTimeout(function() {\\
                    check_connect('arvan','https://www.arvancloud.ir/fa');\\
                    setTimeout(function() {\\
                        check_connect('youtube','https://www.youtube.com/');\\
                        setTimeout(function() {\\
                            check_connect('twitter','https://x.com/');\\
                        }, 1000);\\
                    }, 1000);\\
                }, 3000);\\
" "$STATUS_STAGE" || die 'Could not insert the sequential status checks.'

[ "$(grep -Fc '}, 1000);' "$STATUS_STAGE")" -eq 2 ] || die 'Expected exactly two 1000 ms timers.'
[ "$(grep -Fc '}, 3000);' "$STATUS_STAGE")" -eq 1 ] || die 'Expected exactly one 3000 ms timer.'
grep -qF 'util.shellquote(url)' "$CONTROLLER_STAGE" || die 'Controller URL shell-quoting verification failed.'
grep -qF 'Mozilla/5.0' "$CONTROLLER_STAGE" || die 'Controller User-Agent verification failed.'
grep -qF '127.0.0.1:1070' "$CONTROLLER_STAGE" || die 'Controller SOCKS5 verification failed.'
[ "$(grep -Fc 'local result = luci.sys.exec' "$CONTROLLER_STAGE")" -ge 1 ] || die 'Controller result assignment missing.'

# Both stages are complete and validated. Trap restores both originals on any interruption.
CHANGED=1
mv -f "$STATUS_STAGE" "$STATUS_FILE" || die 'Could not activate status.htm.'
STATUS_STAGE=''
mv -f "$CONTROLLER_STAGE" "$CONTROLLER_FILE" || die 'Could not activate passwall2.lua.'
CONTROLLER_STAGE=''
[ "$(grep -Fc '}, 1000);' "$STATUS_FILE")" -eq 2 ] || die 'Live status verification failed.'
grep -qF 'util.shellquote(url)' "$CONTROLLER_FILE" || die 'Live controller verification failed.'

ACTIVE_TMP="$BACKUP_ROOT/active-backup.tmp.$$"
printf '%s\n' "$BACKUP" > "$ACTIVE_TMP"
ACTIVE_WRITTEN=1
mv -f "$ACTIVE_TMP" "$ACTIVE_FILE"
ACTIVE_TMP=''
CHANGED=0

ok 'Installation completed. Only status.htm and passwall2.lua were replaced.'
info 'Schedule: Arvan +3000 ms, YouTube +4000 ms, X +5000 ms.'
info "Original files: $BACKUP"
info 'No services, UCI, DNS, firewall, packages, or routing settings were changed.'
