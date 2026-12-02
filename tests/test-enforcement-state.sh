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
          readonly_failed build_disk_message; do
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

echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
