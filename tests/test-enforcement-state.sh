#!/bin/bash
# Tests for the enforcement script's cooldown state and dialog parsing.
# Runs as an ordinary user against a private temporary directory: it never
# touches disks, launchd, /var/db or /var/tmp, and never runs the script's main.
#
#   /bin/bash tests/test-enforcement-state.sh

set -u
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
script="$repo_root/DiskEncrypter_Enhanced-NO-ERASE.sh"
work="$(/usr/bin/mktemp -d /private/tmp/diskencrypter-tests.XXXXXX)"
trap '/bin/rm -rf "$work"' EXIT

extract() { sed -n "/^$1() {/,/^}/p" "$script"; }
for fn in prepare_state_dir valid_tracking_entry tracking_file_is_trusted \
          is_recently_processed mark_as_processed dialog_text_value \
          readonly_failed build_disk_message hint_contains_password \
          unmount_volume_with_retries volume_mount_point volume_gone_from mountReadOnly \
          acquire_lock_dir release_lock with_pending_lock valid_pending_entry \
          pending_file_is_trusted _pending_add pending_add _pending_pop pending_pop pending_count \
          fill_name mark_encrypting clear_encrypting is_being_encrypted \
          recover_after_failed_operation volume_after_failed_conversion \
          exception_window_is_open; do
    eval "$(extract "$fn")"
done

log_debug() { :; }; log_info() { :; }; log_warn() { :; }; log_error() { :; }
# Test keys stand in for Volume UUIDs; no diskutil lookups.
volume_tracking_key() {
    case "$1" in
        disk9s1) echo "11111111-2222-3333-4444-555555555555" ;;
        disk9s2) echo "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE" ;;
        *) echo "bsd:$1" ;;
    esac
}

# shellcheck disable=SC2034  # read by exception_window_is_open
EXCEPTION_MAX_REMAINING_SECONDS=3660
STATE_DIR="$work/state"
PROCESSED_VOLUMES_FILE="$STATE_DIR/processed-volumes.txt"
# shellcheck disable=SC2034  # read by the extracted functions
COOLDOWN_SECONDS=30
uuid1="11111111-2222-3333-4444-555555555555"
uuid2="AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"

pass=0; fail=0
check() {
    if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); echo "ok   - $1"
    else fail=$((fail + 1)); echo "FAIL - $1 (expected '$3', got '$2')"; fi
}
result() { "$@" >/dev/null 2>&1 && echo yes || echo no; }
write_state() { prepare_state_dir; printf '%s' "$1" > "$PROCESSED_VOLUMES_FILE"; chmod 600 "$PROCESSED_VOLUMES_FILE"; }

now=$(date +%s)
marker="$work/command-ran"

# 1. An expression in the timestamp field is never evaluated.
write_state "$uuid1|x[\$(touch $marker)]"$'\n'
result is_recently_processed disk9s1 >/dev/null
mark_as_processed disk9s2 >/dev/null 2>&1
check "timestamp expression not executed" "$([[ -e $marker ]] && echo ran || echo not-run)" "not-run"
check "invalid entry dropped on rewrite" "$(grep -c 'touch' "$PROCESSED_VOLUMES_FILE")" "0"

# 2. Recent, old and future entries.
write_state "$uuid1|$((now - 5))"$'\n'
check "recent entry within cooldown" "$(result is_recently_processed disk9s1)" "yes"
write_state "$uuid1|$((now - 300))"$'\n'
check "old entry outside cooldown" "$(result is_recently_processed disk9s1)" "no"
write_state "$uuid1|$((now + 999999))"$'\n'
check "future timestamp ignored" "$(result is_recently_processed disk9s1)" "no"
write_state "$uuid1|0005"$'\n'
check "leading zeros read as decimal, not octal" "$(result is_recently_processed disk9s1)" "no"

# 3. Untrusted files are ignored.
write_state "$uuid1|$now"$'\n'
chmod 644 "$PROCESSED_VOLUMES_FILE"
check "file with mode 644 ignored" "$(result is_recently_processed disk9s1)" "no"
rm -f "$PROCESSED_VOLUMES_FILE"
printf '%s|%s\n' "$uuid1" "$now" > "$work/elsewhere"; chmod 600 "$work/elsewhere"
ln -s "$work/elsewhere" "$PROCESSED_VOLUMES_FILE"
check "symlinked file ignored" "$(result is_recently_processed disk9s1)" "no"
rm -f "$PROCESSED_VOLUMES_FILE"

# 4. Writing keeps valid entries, keys by UUID and leaves mode 600.
write_state "$uuid2|$((now - 2))"$'\n'"garbage line"$'\n'
mark_as_processed disk9s1 >/dev/null 2>&1
check "new entry keyed by UUID" "$(grep -c "^$uuid1|" "$PROCESSED_VOLUMES_FILE")" "1"
check "other valid entry kept" "$(grep -c "^$uuid2|" "$PROCESSED_VOLUMES_FILE")" "1"
check "garbage dropped" "$(grep -c garbage "$PROCESSED_VOLUMES_FILE")" "0"
check "state file mode 600" "$(stat -f %Lp "$PROCESSED_VOLUMES_FILE")" "600"
check "no temp files left" "$(find "$STATE_DIR" -name '.processed-volumes.*' | wc -l | tr -d ' ')" "0"

# 5. A symlinked state directory is refused.
rm -rf "$STATE_DIR"; mkdir "$work/real"; ln -s "$work/real" "$STATE_DIR"
check "symlinked state dir refused" "$(result prepare_state_dir)" "no"
rm -f "$STATE_DIR"

# 6. Dialog JSON parsing keeps the exact value (fictional passwords only).
json='{"Password field" : "pa : ss \"word\"  ", "Confirm" : "x", "button" : "Encrypt"}'
check "password with ' : ' and quotes kept intact" "[$(dialog_text_value "$json" "Password field")]" '[pa : ss "word"  ]'
check "missing field gives empty" "[$(dialog_text_value "$json" "Nope")]" "[]"
check "non-JSON output gives empty" "[$(dialog_text_value "Password field : abc" "Password field")]" "[]"

# 7. Dialog heading tells the truth about read-only state.
# shellcheck disable=SC2034  # read by the extracted functions
headingReadOnly="Mounted read-only"
# shellcheck disable=SC2034
headingReadOnlyFailed="Could not make read-only"
# shellcheck disable=SC2034
noteReadOnlyFailed="Files can still be changed."
# shellcheck disable=SC2034
READONLY_FAILED=" disk9s1 "
check "failed volume detected" "$(result readonly_failed disk9s1)" "yes"
check "other volume not failed" "$(result readonly_failed disk9s11)" "no"
msg=$(build_disk_message "Card" "disk9s1" "ExFAT" "BODY")
check "failed volume gets failure heading" "$([[ $msg == *"Could not make read-only"*"Files can still be changed."*"BODY" ]] && echo yes || echo no)" "yes"
msg=$(build_disk_message "Card" "disk9s2" "ExFAT" "BODY")
check "protected volume gets read-only heading" "$([[ $msg == *"### Mounted read-only"* && $msg != *"Could not"* ]] && echo yes || echo no)" "yes"
check "volume name with % kept literally" "$([[ $(build_disk_message "50%s" "disk9s2" "ExFAT" "B") == *'"50%s"'* ]] && echo yes || echo no)" "yes"

# 8. A hint that contains the password is refused (fictional values).
check "hint containing password refused" "$(result hint_contains_password "my code is Tango 42!" "tango 42")" "yes"
check "unrelated hint accepted" "$(result hint_contains_password "first pet + year" "tango 42")" "no"
check "empty hint accepted" "$(result hint_contains_password "" "tango 42")" "no"
check "regex characters in password matched literally" "$(result hint_contains_password "abc" "a*")" "no"

# 9. Settings source: no settings file means no "plist" source.
settings_block() { sed -n "/^if \[\[ -n \"\$$1\" \]\]; then/,/^fi$/p" "$script"; }
run_settings() {
    # Read by the evaluated settings blocks:
    # shellcheck disable=SC2034
    settingsPlist=$1
    # shellcheck disable=SC2034
    DRY_RUN_CLI=""
    # shellcheck disable=SC2034
    LOG_LEVEL_CLI=""
    eval "$(settings_block DRY_RUN_CLI)"; eval "$(settings_block LOG_LEVEL_CLI)"
    echo "$DRY_RUN|$DRY_RUN_RAW|$LOG_LEVEL|$LOG_LEVEL_RAW"
}
check "missing settings file: defaults, no raw values" "$(run_settings "$work/none.plist")" "no||1|"
/usr/bin/plutil -create xml1 "$work/s.plist"
/usr/bin/plutil -insert dryRun -string yes "$work/s.plist"
/usr/bin/plutil -insert logLevel -string 2 "$work/s.plist"
check "settings file values used" "$(run_settings "$work/s.plist")" "yes|yes|2|2"
/usr/bin/plutil -replace logLevel -string 9 "$work/s.plist"
check "invalid log level ignored" "$(run_settings "$work/s.plist" | cut -d'|' -f3,4)" "1|"

# 10. The password is never passed to diskutil as an argument.
check "no -passphrase arguments in the script" "$(grep -c -- '-passphrase "' "$script")" "0"
check "stdin passphrase used for all four calls" "$(grep -cE 'printf .%s. "\$Password" \| diskutil apfs (encrypt|unlock)Volume .*-stdinpassphrase' "$script")" "4"

# 11. Read-only step fails closed. A stand-in diskutil simulates each outcome;
#     no real disk is touched.
calls="$work/diskutil-calls"
# Mount state lives in a file: diskutil often runs in a $( ) subshell.
mounted="$work/fake-mounted"
diskutil() {
    if [[ "$1 $2" == "unmount force" ]]; then echo force >> "$calls"; [[ $FAKE_FORCE == ok ]]; return; fi
    case "$1" in
        unmount) echo unmount >> "$calls"
                 (( $(grep -c '^unmount$' "$calls") > FAKE_BUSY )) || { echo "dissented by PID 1 (test)"; return 1; }
                 [[ ${FAKE_STICKY:-no} == yes ]] || echo no > "$mounted" ;;   # sticky: reports success, stays mounted
        eject)   echo eject >> "$calls"
                 case $FAKE_EJECT in
                     ok) echo no > "$mounted"; return 0 ;;
                     gone) echo no > "$mounted"; return 1 ;;   # ejected, but reports failure
                     *) return 1 ;;
                 esac ;;
        mount)   echo mount >> "$calls"
                 case $FAKE_MOUNT in
                     ok) echo yes > "$mounted"; return 0 ;;
                     failmounted) echo yes > "$mounted"; return 1 ;;   # fails, but it is mounted anyway
                     *) return 1 ;;
                 esac ;;
        list)    [[ -n ${FAKE_CONTAINER:-} ]] && echo "   Physical Store disk9s2 -> Container $FAKE_CONTAINER" ;;
        info)    mp=""; [[ $(cat "$mounted") == yes ]] && mp="/Volumes/DiskEncrypterTestCard-$$"
                 printf '<?xml version="1.0"?><plist version="1.0"><dict><key>WritableVolume</key><%s/><key>MountPoint</key><string>%s</string></dict></plist>' "$FAKE_WRITABLE" "$mp" ;;
    esac
}
log_operation() { :; }; record_enforcement_failure() { :; }
# shellcheck disable=SC2034
DRY_RUN="no"
# shellcheck disable=SC2034
READONLY_RETRY_ATTEMPTS=10
# shellcheck disable=SC2034
READONLY_RETRY_DELAY=0
ro() {   # busy-count eject mount writable force [sticky]
    : > "$calls"; FAKE_BUSY=$1; FAKE_EJECT=$2; FAKE_MOUNT=$3; FAKE_WRITABLE=$4; echo yes > "$mounted"; FAKE_STICKY=${6:-no}
    # shellcheck disable=SC2034
    forceUnmountOnFailure=$5; FAKE_FORCE=ok
    mountReadOnly disk9s1 Card >/dev/null 2>&1; echo $?
}
check "busy 3 times, then read-only: verified" "$(ro 3 fail ok false no)" "0"
check "busy until the end, eject refused, no force: still writable" "$(ro 99 fail ok false no)" "1"
check "  ...and force was not used" "$(grep -c '^force$' "$calls")" "0"
check "  ...after 10 unmount attempts" "$(grep -c '^unmount$' "$calls")" "10"
check "busy until the end, eject works: taken offline" "$(ro 99 ok ok false no)" "2"
check "eject reports failure but card is gone (built-in SD slot): taken offline" "$(ro 99 gone ok false no)" "2"
check "busy until the end, force allowed: forced, then read-only" "$(ro 99 fail ok false yes)" "0"
check "read-only mount fails: left unmounted" "$(ro 0 fail fail false no)" "2"
check "mounts writable anyway: unmounted again" "$(ro 0 fail ok true no)" "2"
check "read-only mount fails but it is mounted writable: not taken offline" "$(ro 0 fail failmounted true no yes)" "1"
check "read-only mount fails but it is mounted read-only: verified" "$(ro 0 fail failmounted false no)" "0"
check "read-only mount fails, mounted writable, unmount works: taken offline" "$(ro 0 fail failmounted true no)" "2"
check "mounts writable, unmount reports success but it stays: still writable" "$(ro 0 fail ok true no yes)" "1"

# 11b. After a failed encryption or conversion, the notice states the measured
#      result, never an assumed "read-only again".
notice="$work/notice"
show_notice() { printf '%s' "$1" > "$notice"; }
log_operation() { :; }
fail_msg="### Encryption did not complete\n\n**{name}** could not be encrypted."
old_msg="### Old\n\n**{name}** was not encrypted and is read-only again."
recover() {   # message busy eject mount writable [sticky]
    : > "$calls"; FAKE_BUSY=$2; FAKE_EJECT=$3; FAKE_MOUNT=$4; FAKE_WRITABLE=$5; echo yes > "$mounted"; FAKE_STICKY=${6:-no}
    # shellcheck disable=SC2034
    forceUnmountOnFailure=no
    recover_after_failed_operation disk9s1 Card "$1" "$fail_msg" >/dev/null 2>&1; echo $?
}
check "failure, then read-only: result 0" "$(recover "$fail_msg" 0 fail ok false)" "0"
check "  ...notice says read-only again" "$(grep -c 'It is read-only again.' "$notice")" "1"
check "  ...and names the disk" "$(grep -c '"Card"\*\* could not be encrypted' "$notice")" "1"
check "failure, then ejected: result 2" "$(recover "$fail_msg" 99 ok ok false)" "2"
check "  ...notice says taken offline" "$(grep -c 'taken offline' "$notice")" "1"
check "  ...and not read-only again" "$(grep -c 'read-only again' "$notice")" "0"
check "failure, then still writable: result 1" "$(recover "$fail_msg" 99 fail ok false)" "1"
check "  ...notice says not confirmed, eject it" "$(grep -c 'could not be confirmed. Stop writing to it and eject it.' "$notice")" "1"
check "  ...and not read-only again" "$(grep -c 'read-only again' "$notice")" "0"
check "old 'read-only again' message, still writable: default shown" "$(recover "$old_msg" 99 fail ok false; grep -c 'read-only again' "$notice")" "1
0"
check "old 'read-only again' message, read-only: used, no second line" "$(recover "$old_msg" 0 fail ok false >/dev/null; grep -o 'read-only again' "$notice" | wc -l | tr -d ' ')" "1"
check "default failure messages never claim read-only" "$(grep -E '^ *default(Encryption|Conversion)FailedMessage=' "$script" | grep -c 'read-only')" "0"
check "no failure branch shows a notice without measuring" "$(grep -c 'show_notice "$(fill_name "$\(encryption\|conversion\)FailedMessage' "$script")" "0"

# 11c. After a failed conversion the converted volume is protected if a
#      container was left; otherwise the original identifier.
FAKE_CONTAINER=disk12; volume_after_failed_conversion disk9 disk9s2 >/dev/null
check "partial conversion: protect the container's volume" "$PROTECT_VOLUME_ID" "disk12s1"
FAKE_CONTAINER=""; volume_after_failed_conversion disk9 disk9s2 >/dev/null
check "no container: protect the original volume" "$PROTECT_VOLUME_ID" "disk9s2"

# 11d. The LaunchDaemon runs on every mount, within seconds of an exception
#      change, and at least every 5 minutes.
daemon="$repo_root/packaging/com.custom.diskencrypter.plist"
check "daemon watches the exception file" "$(/usr/bin/plutil -extract WatchPaths xml1 -o - "$daemon" | grep -c '<string>/var/db/DiskEncrypter/active-exception.plist</string>')" "1"
# A watch on /Volumes fires for every write inside every mounted volume
# (launchd watches are recursive), so new disks are found with StartOnMount.
check "daemon does not watch /Volumes" "$(/usr/bin/plutil -extract WatchPaths xml1 -o - "$daemon" | grep -c '<string>/Volumes</string>')" "0"
check "daemon runs when a file system is mounted" "$(/usr/bin/plutil -extract StartOnMount raw -o - "$daemon")" "true"
check "daemon runs every 5 minutes" "$(/usr/bin/plutil -extract StartInterval raw -o - "$daemon")" "300"

# 11e. The package caps the logs: newsyslog rotates both at 1 MB, 5 copies.
rotation="$repo_root/packaging/com.custom.diskencrypter.newsyslog.conf"
check "rotation rule covers the main log" "$(grep -cE '^/var/log/diskencrypter.log +root:wheel +644 +5 +1024 +\* +NJ$' "$rotation")" "1"
check "rotation rule covers the error log" "$(grep -cE '^/var/log/diskencrypter_error.log +root:wheel +644 +5 +1024 +\* +NJ$' "$rotation")" "1"
check "package installs the rotation rule" "$(grep -c 'private/etc/newsyslog.d/com.custom.diskencrypter.conf' "$repo_root/packaging/build-pkg.sh")" "3"
check "postinstall sets the rule's owner and mode" "$(grep -c 'rotation_conf' "$repo_root/packaging/scripts/postinstall")" "3"
check "uninstall removes the rotation rule" "$(grep -c 'newsyslog.d/com.custom.diskencrypter.conf' "$repo_root/uninstall_launchdaemon.sh")" "1"

# 12. Pending-dialog queue: protection adds, the dialog worker takes in order.
rm -rf "$STATE_DIR"
PENDING_FILE="$STATE_DIR/pending-dialogs.txt"
# shellcheck disable=SC2034
PENDING_LOCK="$STATE_DIR/.pending.lock"
pending_add APFS disk9 disk9s1 no "USB|Stick" >/dev/null
pending_add NonEncryptable disk8 disk8s1 yes "Card"$'\n'"Two" >/dev/null
pending_add APFS disk9 disk9s1 yes "USB|Stick" >/dev/null   # same volume again: replaces
check "queue holds one entry per volume" "$(pending_count)" "2"
check "queue file is mode 600" "$(stat -f %Lp "$PENDING_FILE")" "600"
first=$(pending_pop)
check "oldest volume comes out first, newline stripped" "$first" "NonEncryptable|disk8|disk8s1||yes|CardTwo"
second=$(pending_pop)
check "re-queued volume keeps newest state and | in its name" "$second" "APFS|disk9|disk9s1|$uuid1|yes|USB|Stick"
check "empty queue reports nothing" "$(pending_pop >/dev/null 2>&1 && echo got || echo empty)" "empty"
printf 'garbage\nAPFS|disk1|disk1s1||no|$(touch %s)\n' "$marker" >> "$PENDING_FILE"
check "malformed lines skipped, odd names kept as text" "$(pending_pop)" "APFS|disk1|disk1s1||no|\$(touch $marker)"
check "nothing in a queued name was executed" "$([[ -e $marker ]] && echo ran || echo not-run)" "not-run"

# 13. Locks: a dead owner's lock is taken over; a live owner's is not.
lock="$work/test.lock"
mkdir "$lock"; echo 999999 > "$lock/pid"
check "stale lock (dead owner) taken over" "$(result acquire_lock_dir "$lock" 0)" "yes"
rm -rf "$lock"; mkdir "$lock"; sleep 30 & live=$!; echo "$live" > "$lock/pid"
check "live owner's lock respected" "$(result acquire_lock_dir "$lock" 0)" "no"
# shellcheck disable=SC2034
HELD_LOCKS=("$lock")
release_lock
check "release_lock leaves another process's lock alone" "$([[ -d $lock ]] && echo kept || echo removed)" "kept"
kill "$live" 2>/dev/null; wait "$live" 2>/dev/null

# 14. The dialog worker is never started with nohup, which fails in a system
#     LaunchDaemon ("can't detach from console") without running anything.
check "no nohup outside comments" "$(grep -cE '^[[:space:]]*[^#[:space:]].*\bnohup\b' "$script")" "0"
check "worker started as a background process" "$(grep -cE '^[[:space:]]*/bin/bash "\$SCRIPT_PATH" --dialogs' "$script")" "1"

# 15. Notices: names fill the {name} placeholder literally.
check "name placed in message" "$(fill_name 'Done: **{name}** ok, {name}' 'Card')" 'Done: **"Card"** ok, "Card"'
check "name with & and backslash kept" "$(fill_name '{name}' 'A&B\x')" '"A&B\x"'

# 16. The dialog tells the user when more disks are queued.
# shellcheck disable=SC2034
READONLY_FAILED=" "
# shellcheck disable=SC2034
DISKS_WAITING=2
check "two more disks waiting" "$([[ $(build_disk_message C disk9s2 APFS B) == *"2 more disks are waiting"* ]] && echo yes || echo no)" "yes"
# shellcheck disable=SC2034
DISKS_WAITING=1
check "one more disk waiting" "$([[ $(build_disk_message C disk9s2 APFS B) == *"1 more disk is waiting"* ]] && echo yes || echo no)" "yes"
# shellcheck disable=SC2034
DISKS_WAITING=0
check "no line when nothing waits" "$([[ $(build_disk_message C disk9s2 APFS B) == *waiting* ]] && echo yes || echo no)" "no"

# 17. A disk being encrypted is left alone by the protection pass, but only
#     while the worker that marked it is still running.
# shellcheck disable=SC2034
ENCRYPTING_MARKER="$STATE_DIR/encrypting"
clear_encrypting
mark_encrypting disk9s1; mark_encrypting disk9s3
check "marked disk is being encrypted" "$(result is_being_encrypted disk9s1)" "yes"
check "second marked disk too" "$(result is_being_encrypted disk9s3)" "yes"
check "other disk is not" "$(result is_being_encrypted disk9s2)" "no"
printf 'disk9s4|999999\n' >> "$ENCRYPTING_MARKER"
check "marker from a dead worker ignored" "$(result is_being_encrypted disk9s4)" "no"
clear_encrypting
check "cleared marker" "$(result is_being_encrypted disk9s1)" "no"

# 18. Inventory checks are pinned to this release: their hashes and version
#     must match the repository's script and LaunchDaemon. Update the pins
#     in inventory/scripts with every release.
inv="$repo_root/inventory/scripts"
script_sha=$(shasum -a 256 "$script" | cut -d' ' -f1)
plist_sha=$(shasum -a 256 "$repo_root/packaging/com.custom.diskencrypter.plist" | cut -d' ' -f1)
script_version=$(sed -nE 's/^[[:space:]]*log_info "Version: ([0-9]+(\.[0-9]+)+).*$/\1/p' "$script" | head -1)
for f in check-installed-script-version.sh check-script-integrity.sh check-installation-health.sh; do
    check "$f pins the current script hash" "$(grep -c "$script_sha" "$inv/$f")" "1"
done
check "health check pins the current LaunchDaemon hash" "$(grep -c "$plist_sha" "$inv/check-installation-health.sh")" "1"
check "health check expects the current version" "$(grep -c "!= $script_version ]]" "$inv/check-installation-health.sh")" "2"
check "integrity check names the current version" "$(grep -c "verified-$script_version-no-erase" "$inv/check-script-integrity.sh")" "1"
for f in "$inv"/check-*.sh; do
    check "$(basename "$f") parses" "$(/bin/bash -n "$f" 2>&1 && echo ok)" "ok"
done

# 19. HFS+ and ExFAT/FAT/NTFS disks arrive as /dev/diskN; they must queue.
#     In 2.4.11 they were rejected, so camera cards never got a dialog.
rm -f "$PENDING_FILE"
check "/dev/ disk identifier queues" "$(result pending_add NonEncryptable /dev/disk6 disk6s1 no SD_Card)" "yes"
check "queued entry uses the plain identifier" "$(pending_pop)" "NonEncryptable|disk6|disk6s1||no|SD_Card"
check "HFS+ with /dev/ identifier queues" "$(result pending_add HFS /dev/disk7 disk7s2 no Old)" "yes"
pending_pop >/dev/null

# 20. An exception record is honoured only for a window the app can grant:
#     at most 60 minutes plus a minute of margin, and never once expired.
check "active, 59 minutes left, honoured" "$(result exception_window_is_open active $((now + 3540)) "$now")" "yes"
check "activating, 5 minutes left, honoured" "$(result exception_window_is_open activating $((now + 300)) "$now")" "yes"
check "61 minutes left, honoured (margin)" "$(result exception_window_is_open active $((now + 3660)) "$now")" "yes"
check "just over the cap ignored" "$(result exception_window_is_open active $((now + 3661)) "$now")" "no"
check "2 hours left ignored" "$(result exception_window_is_open active $((now + 7200)) "$now")" "no"
check "a year left ignored" "$(result exception_window_is_open active $((now + 31536000)) "$now")" "no"
check "expired ignored" "$(result exception_window_is_open active "$now" "$now")" "no"
check "expirationPending ignored" "$(result exception_window_is_open expirationPending $((now + 300)) "$now")" "no"
check "non-numeric expiry ignored" "$(result exception_window_is_open active "1e9" "$now")" "no"
check "expression in expiry not evaluated" "$(result exception_window_is_open active "now+1" "$now")" "no"
check "leading zeros read as decimal" "$(result exception_window_is_open active "0$((now + 300))" "$now")" "yes"

echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
