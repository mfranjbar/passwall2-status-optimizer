#!/bin/sh
# Passwall2 Status Optimizer - transactional two-file installer
set -eu
umask 077

STATUS_URL='https://raw.githubusercontent.com/iranopenwrt/auto/refs/heads/main/resources/status.htm'
STATUS_FILE='/usr/lib/lua/luci/view/passwall2/global/status.htm'
CONTROLLER_FILE='/usr/lib/lua/luci/controller/passwall2.lua'
BACKUP_ROOT='/root/backup/passwall2-status-optimizer'
WORK=''
BACKUP=''
STATUS_STAGE=''
CONTROLLER_STAGE=''
CHANGED=0
ROLLBACK_FAILED=0
INSTALL_SUCCESS=0

info() { printf '[INFO] %s\n' "$*"; }
ok() { printf '[OK] %s\n' "$*"; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

rollback() {
    [ "$CHANGED" -eq 1 ] || return 0
    printf '[WARN] Rolling back the two Passwall2 files.\n' >&2
    ROLLBACK_OK=1
    if [ -n "$BACKUP" ] && [ -f "$BACKUP/status.htm.before" ] && [ -f "$BACKUP/passwall2.lua.before" ]; then
        cp -p "$BACKUP/status.htm.before" "$STATUS_FILE" || ROLLBACK_OK=0
        cp -p "$BACKUP/passwall2.lua.before" "$CONTROLLER_FILE" || ROLLBACK_OK=0
        cmp -s "$BACKUP/status.htm.before" "$STATUS_FILE" || ROLLBACK_OK=0
        cmp -s "$BACKUP/passwall2.lua.before" "$CONTROLLER_FILE" || ROLLBACK_OK=0
    else
        ROLLBACK_OK=0
    fi
    if [ "$ROLLBACK_OK" -eq 1 ]; then
        CHANGED=0
        printf '[OK] Both original files were restored.\n' >&2
    else
        ROLLBACK_FAILED=1
        CHANGED=0
        printf '[ERROR] Automatic rollback was incomplete. Temporary recovery backup retained at: %s\n' "$BACKUP" >&2
        printf '[ERROR] Do not delete that directory; it contains the original Passwall2 files.\n' >&2
    fi
}
cleanup() {
    CLEANUP_STATUS=$?
    trap - EXIT
    set +e

    rollback

    [ -z "$STATUS_STAGE" ] || rm -f "$STATUS_STAGE"
    [ -z "$CONTROLLER_STAGE" ] || rm -f "$CONTROLLER_STAGE"

    if [ "$INSTALL_SUCCESS" -eq 1 ]; then
        LEGACY_REMOVED=0
        for OLD_BACKUP in "$BACKUP_ROOT"/????????-?????? "$BACKUP_ROOT"/????????-??????-[0-9]*; do
            [ -d "$OLD_BACKUP" ] && [ ! -L "$OLD_BACKUP" ] || continue
            OLD_NAME=$(printf '%s' "$OLD_BACKUP" | sed 's|.*/||')
            printf '%s\n' "$OLD_NAME" | grep -Eq '^[0-9]{8}-[0-9]{6}(-[0-9]+)?$' || continue
            [ -f "$OLD_BACKUP/status.htm.before" ] && [ ! -L "$OLD_BACKUP/status.htm.before" ] || continue
            [ -f "$OLD_BACKUP/passwall2.lua.before" ] && [ ! -L "$OLD_BACKUP/passwall2.lua.before" ] || continue
            if rm -rf "$OLD_BACKUP"; then
                LEGACY_REMOVED=1
            else
                printf '[WARN] Could not remove previous optimizer backup: %s\n' "$OLD_BACKUP" >&2
            fi
        done
        if [ -f "$BACKUP_ROOT/active-backup" ] && [ ! -L "$BACKUP_ROOT/active-backup" ]; then
            if rm -f "$BACKUP_ROOT/active-backup"; then
                LEGACY_REMOVED=1
            else
                printf '[WARN] Could not remove legacy active-backup marker.\n' >&2
            fi
        fi
        [ "$LEGACY_REMOVED" -eq 0 ] || printf '[OK] Previous optimizer backups removed.\n'
    fi

    if [ -n "$BACKUP" ] && [ "$ROLLBACK_FAILED" -eq 0 ] &&
       [ "$BACKUP" = "$BACKUP_ROOT/"* ] && [ -d "$BACKUP" ] && [ ! -L "$BACKUP" ]; then
        if rm -rf "$BACKUP"; then
            if [ "$INSTALL_SUCCESS" -eq 1 ]; then
                printf '[OK] Current temporary backup removed after successful verification.\n'
            fi
        else
            printf '[WARN] Could not remove current temporary backup: %s\n' "$BACKUP" >&2
        fi
    fi

    if [ -n "$WORK" ] && [ -d "$WORK" ] && [ ! -L "$WORK" ]; then
        rm -rf "$WORK" || printf '[WARN] Could not remove temporary work directory: %s\n' "$WORK" >&2
    fi
    exit "$CLEANUP_STATUS"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

[ "$(id -u)" = 0 ] || die 'Run as root.'
[ -f /etc/openwrt_release ] || die 'This installer is intended for OpenWrt/ImmortalWrt.'
for cmd in wget sed grep cp cmp mkdir date mv rm awk; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
done

[ -f "$STATUS_FILE" ] && [ ! -L "$STATUS_FILE" ] || die "Passwall2 status page missing or is a symlink: $STATUS_FILE"
[ -f "$CONTROLLER_FILE" ] && [ ! -L "$CONTROLLER_FILE" ] || die "Passwall2 controller missing or is a symlink: $CONTROLLER_FILE"

# Require both known controller endpoints; do not patch unknown versions.
grep -q '^function connect_status()' "$CONTROLLER_FILE" ||
    die 'connect_status() was not found in passwall2.lua.'
grep -q '^function urltest_node()' "$CONTROLLER_FILE" ||
    die 'urltest_node() was not found in passwall2.lua.'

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

# Keep curl only in connect_status(); restore urltest_node() to Passwall2's original test.sh flow.
CONTROLLER_LINE='local result = luci.sys.exec(string.format('\''curl --connect-timeout 3 %s -o /dev/null -I -sk -A "Mozilla/5.0" -w "%%{http_code}:%%{time_appconnect}" %s'\'', (url:find("youtube.com", 1, true) or url:find("x.com", 1, true) or url:find("twitter.com", 1, true)) and "--socks5-hostname 127.0.0.1:1070" or "", util.shellquote(url)))'
URLTEST_FUNCTION='function urltest_node()
        local index = http.formvalue("index")
        local id = http.formvalue("id")
        local e = {}
        e.index = index
        local result = luci.sys.exec(string.format("/usr/share/passwall2/test.sh url_test_node %s %s", id, "urltest_node"))
        local code = tonumber(luci.sys.exec("echo -n '\''" .. result .. "'\'' | awk -F '\'':'\'' '\''{print $1}'\''") or "0")
        if code ~= 0 then
                local use_time = luci.sys.exec("echo -n '\''" .. result .. "'\'' | awk -F '\'':'\'' '\''{print $2}'\''")
                if use_time:find("%.") then
                        e.use_time = string.format("%.2f", use_time * 1000)
                else
                        e.use_time = string.format("%.2f", use_time / 1000)
                end
        end
        http_write_json(e)
end'
awk -v replacement="$CONTROLLER_LINE" -v original_urltest="$URLTEST_FUNCTION" '
    /^function connect_status\(\)/ { in_connect = 1; print; next }
    in_connect && /local result = luci\.sys\.exec\(.*curl/ { connect_count++; print replacement; next }
    in_connect && /^end$/ { in_connect = 0; print; next }
    /^function urltest_node\(\)/ { urltest_count++; print original_urltest; skipping_urltest = 1; next }
    skipping_urltest && /^end$/ { skipping_urltest = 0; next }
    skipping_urltest { next }
    { print }
    END { if (connect_count != 1 || urltest_count != 1 || skipping_urltest) exit 7 }
' "$CONTROLLER_STAGE" > "$WORK/controller.new" || die 'Controller function replacement did not match exactly once.'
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
grep -qF '/usr/share/passwall2/test.sh url_test_node %s %s' "$CONTROLLER_STAGE" || die 'Original Passwall2 urltest_node flow was not restored.'
awk '/^function urltest_node\(\)/ { inside=1; next } inside && /^end$/ { inside=0; next } inside && /curl/ { bad=1 } END { exit bad }' "$CONTROLLER_STAGE" ||
    die 'curl must not appear inside urltest_node().'
[ "$(grep -Fc 'local result = luci.sys.exec' "$CONTROLLER_STAGE")" -ge 1 ] || die 'Controller result assignment missing.'

# Both stages are complete and validated. Trap restores both originals on any interruption.
CHANGED=1
mv -f "$STATUS_STAGE" "$STATUS_FILE" || die 'Could not activate status.htm.'
STATUS_STAGE=''
mv -f "$CONTROLLER_STAGE" "$CONTROLLER_FILE" || die 'Could not activate passwall2.lua.'
CONTROLLER_STAGE=''
[ "$(grep -Fc '}, 1000);' "$STATUS_FILE")" -eq 2 ] || die 'Live status verification failed.'
grep -qF 'util.shellquote(url)' "$CONTROLLER_FILE" || die 'Live controller verification failed.'

CHANGED=0
INSTALL_SUCCESS=1

ok 'Installation completed. Only status.htm and passwall2.lua were replaced.'
info 'Schedule: Arvan +3000 ms, YouTube +4000 ms, X +5000 ms.'
info 'Current and recognized legacy optimizer backups will be removed after successful verification.'
info 'No services, UCI, DNS, firewall, packages, or routing settings were changed.'
 || continue
            [ -f "$OLD_BACKUP/status.htm.before" ] && [ ! -L "$OLD_BACKUP/status.htm.before" ] || continue
            [ -f "$OLD_BACKUP/passwall2.lua.before" ] && [ ! -L "$OLD_BACKUP/passwall2.lua.before" ] || continue
            if rm -rf "$OLD_BACKUP"; then
                LEGACY_REMOVED=1
            else
                printf '[WARN] Could not remove previous optimizer backup: %s\n' "$OLD_BACKUP" >&2
            fi
        done
        if [ -f "$BACKUP_ROOT/active-backup" ] && [ ! -L "$BACKUP_ROOT/active-backup" ]; then
            if rm -f "$BACKUP_ROOT/active-backup"; then
                LEGACY_REMOVED=1
            else
                printf '[WARN] Could not remove legacy active-backup marker.\n' >&2
            fi
        fi
        [ "$LEGACY_REMOVED" -eq 0 ] || printf '[OK] Previous optimizer backups removed.\n'
    fi

    if [ -n "$BACKUP" ] && [ "$ROLLBACK_FAILED" -eq 0 ] &&
       [ "$BACKUP" = "$BACKUP_ROOT/"* ] && [ -d "$BACKUP" ] && [ ! -L "$BACKUP" ]; then
        if rm -rf "$BACKUP"; then
            if [ "$INSTALL_SUCCESS" -eq 1 ]; then
                printf '[OK] Current temporary backup removed after successful verification.\n'
            fi
        else
            printf '[WARN] Could not remove current temporary backup: %s\n' "$BACKUP" >&2
        fi
    fi

    if [ -n "$WORK" ] && [ -d "$WORK" ] && [ ! -L "$WORK" ]; then
        rm -rf "$WORK" || printf '[WARN] Could not remove temporary work directory: %s\n' "$WORK" >&2
    fi
    exit "$CLEANUP_STATUS"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

[ "$(id -u)" = 0 ] || die 'Run as root.'
[ -f /etc/openwrt_release ] || die 'This installer is intended for OpenWrt/ImmortalWrt.'
for cmd in wget sed grep cp cmp mkdir date mv rm awk; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
done

[ -f "$STATUS_FILE" ] && [ ! -L "$STATUS_FILE" ] || die "Passwall2 status page missing or is a symlink: $STATUS_FILE"
[ -f "$CONTROLLER_FILE" ] && [ ! -L "$CONTROLLER_FILE" ] || die "Passwall2 controller missing or is a symlink: $CONTROLLER_FILE"

# Require both known controller endpoints; do not patch unknown versions.
grep -q '^function connect_status()' "$CONTROLLER_FILE" ||
    die 'connect_status() was not found in passwall2.lua.'
grep -q '^function urltest_node()' "$CONTROLLER_FILE" ||
    die 'urltest_node() was not found in passwall2.lua.'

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

# Keep curl only in connect_status(); restore urltest_node() to Passwall2's original test.sh flow.
CONTROLLER_LINE='local result = luci.sys.exec(string.format('\''curl --connect-timeout 3 %s -o /dev/null -I -sk -A "Mozilla/5.0" -w "%%{http_code}:%%{time_appconnect}" %s'\'', (url:find("youtube.com", 1, true) or url:find("x.com", 1, true) or url:find("twitter.com", 1, true)) and "--socks5-hostname 127.0.0.1:1070" or "", util.shellquote(url)))'
URLTEST_FUNCTION='function urltest_node()
        local index = http.formvalue("index")
        local id = http.formvalue("id")
        local e = {}
        e.index = index
        local result = luci.sys.exec(string.format("/usr/share/passwall2/test.sh url_test_node %s %s", id, "urltest_node"))
        local code = tonumber(luci.sys.exec("echo -n '\''" .. result .. "'\'' | awk -F '\'':'\'' '\''{print $1}'\''") or "0")
        if code ~= 0 then
                local use_time = luci.sys.exec("echo -n '\''" .. result .. "'\'' | awk -F '\'':'\'' '\''{print $2}'\''")
                if use_time:find("%.") then
                        e.use_time = string.format("%.2f", use_time * 1000)
                else
                        e.use_time = string.format("%.2f", use_time / 1000)
                end
        end
        http_write_json(e)
end'
awk -v replacement="$CONTROLLER_LINE" -v original_urltest="$URLTEST_FUNCTION" '
    /^function connect_status\(\)/ { in_connect = 1; print; next }
    in_connect && /local result = luci\.sys\.exec\(.*curl/ { connect_count++; print replacement; next }
    in_connect && /^end$/ { in_connect = 0; print; next }
    /^function urltest_node\(\)/ { urltest_count++; print original_urltest; skipping_urltest = 1; next }
    skipping_urltest && /^end$/ { skipping_urltest = 0; next }
    skipping_urltest { next }
    { print }
    END { if (connect_count != 1 || urltest_count != 1 || skipping_urltest) exit 7 }
' "$CONTROLLER_STAGE" > "$WORK/controller.new" || die 'Controller function replacement did not match exactly once.'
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
grep -qF '/usr/share/passwall2/test.sh url_test_node %s %s' "$CONTROLLER_STAGE" || die 'Original Passwall2 urltest_node flow was not restored.'
awk '/^function urltest_node\(\)/ { inside=1; next } inside && /^end$/ { inside=0; next } inside && /curl/ { bad=1 } END { exit bad }' "$CONTROLLER_STAGE" ||
    die 'curl must not appear inside urltest_node().'
[ "$(grep -Fc 'local result = luci.sys.exec' "$CONTROLLER_STAGE")" -ge 1 ] || die 'Controller result assignment missing.'

# Both stages are complete and validated. Trap restores both originals on any interruption.
CHANGED=1
mv -f "$STATUS_STAGE" "$STATUS_FILE" || die 'Could not activate status.htm.'
STATUS_STAGE=''
mv -f "$CONTROLLER_STAGE" "$CONTROLLER_FILE" || die 'Could not activate passwall2.lua.'
CONTROLLER_STAGE=''
[ "$(grep -Fc '}, 1000);' "$STATUS_FILE")" -eq 2 ] || die 'Live status verification failed.'
grep -qF 'util.shellquote(url)' "$CONTROLLER_FILE" || die 'Live controller verification failed.'

CHANGED=0
INSTALL_SUCCESS=1

ok 'Installation completed. Only status.htm and passwall2.lua were replaced.'
info 'Schedule: Arvan +3000 ms, YouTube +4000 ms, X +5000 ms.'
info 'The temporary backup will be removed after this successful verification.'
info 'No services, UCI, DNS, firewall, packages, or routing settings were changed.'
