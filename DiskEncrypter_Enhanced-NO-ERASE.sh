#!/bin/bash

# Created by Thijs Xhaflaire, on 01/10/2022
# Modified on 12/07/2023
# Fixed and improved for macOS 15+ compatibility - 12/03/2025
# Enhanced with comprehensive logging and dry-run mode
# v2.3 - 12/09/2025 - Auto-mount unencrypted disks as read-only before prompting user
#                   - Updated dialog options: "Keep Read-Only", "Eject", "Encrypt"
#                   - Improved user workflow with safer default (read-only mount)
# v2.4 - 12/10/2025 - For non-HFS/APFS disks (exFAT, FAT, NTFS), removed erase/encrypt option
#                   - Only "Keep Read-Only" and "Eject" options available for camera cards
#                   - Added explanatory dialog explaining why encryption requires erasure
#                   - Protects non-backed up drives from accidental data loss
# v2.4.2 - 12/10/2025 - Improved dialog layout with infobox for detailed instructions
#                     - Reduced main message text to prevent scrolling
#                     - Better user experience with cleaner dialog presentation
# v2.4.3 - 12/10/2025 - Fixed duplicate dialog issue caused by LaunchDaemon re-triggering
#                     - Added lock file mechanism to prevent concurrent runs
#                     - Added processed volumes tracking to prevent re-processing
#                     - Prevents feedback loop from disk unmount events
# v2.4.4 - 12/12/2025 - Fixed password regex to allow spaces in passwords
#                     - Fixed typo in error message: "leasts" -> "least"
# v2.4.5 - 12/15/2025 - Fixed password hint regex to allow spaces in hints
#                    -  Fixed in Managed Preferences 2nd fix and installer makers
#                     - Changed hintRegex from "^[^\s]{6,}$" to "^.{6,}$"
#                     - Updated hint error message for clarity
# v2.4.6 - 10/29/2026 - Added protected, time-limited UUID exceptions for
#                     - Disk Encrypter Access without unloading global protection
# v2.4.7 - 12/02/2026 - Security hardening
#                     - Cooldown state moved from /var/tmp to root-only
#                       /var/db/DiskEncrypter; entries validated before use
#                     - Volumes are made read-only before the cooldown check;
#                       cooldown is keyed by Volume UUID and only suppresses dialogs
#                     - Read-only step unmounts one volume, not the whole disk,
#                       checks each result and reads the mount state back
#                     - Enforces with no console user (login window, boot, logout)
#                     - Password read from swiftDialog JSON output with a
#                       confirmation field; " : " in a password no longer truncates it
#                     - swiftDialog download off by default; fallback uses a
#                       private temp dir and checks every step
# v2.4.8 - 12/02/2026 - exFAT/FAT/NTFS dialog: sidebar text was cut off because the
#                       sidebar does not scroll; dialog now 700x600, and the
#                       sidebar warns not to erase or encrypt camera cards
#                     - All three disk dialogs share one layout: disk line,
#                       heading, short list of choices; APFS/HFS+ dialogs sized 820x720
#                     - Heading says "Could not make this disk read-only" when
#                       the read-only step failed, and the cooldown never hides it
#                     - Default icon was missing on current macOS; now an external
#                       drive icon, an SD card symbol for ExFAT/FAT/NTFS, and a
#                       built-in symbol whenever a configured icon file is missing
#                     - ExFAT/FAT/NTFS dialog: Keep Read-Only is now the default
#                       (blue) button; Eject is the secondary button
# v2.4.9 - 12/02/2026 - Password goes to diskutil on standard input
#                       (-stdinpassphrase), never in a command argument
#                     - Default password minimum raised from 4 to 8 characters
#                     - A hint that contains the password is not saved
#                     - Encrypt and hint steps unmount only the volume, not the disk
#                     - Warnings and errors also go to the main log
#                     - Log no longer reports "source: plist" when there is no
#                       settings file
#                     - Read-only step fails closed: retries a busy volume for about
#                       30 seconds, then tries eject; leaves it unmounted if the
#                       read-only mount fails. forceUnmountOnFailure (default no)
#                       allows a forced unmount as the last step
#                     - Keep Read-Only on a disk that failed tries again
#                     - "No supported unencrypted partitions" is now verbose-only
#                     - Protection never waits for a dialog: the protection pass
#                       queues dialogs in a root-only file and a separate dialog
#                       worker (--dialogs) shows them one at a time
#                     - Dialogs open on top and centred, and close after
#                       dialogTimeoutSeconds (default 900) as Keep Read-Only
#                     - LaunchDaemon: AbandonProcessGroup, and StartInterval 900 as
#                       a safety-net protection pass
#                     - Routine "skipping" lines are verbose-only
# v2.4.10 - 12/02/2026 - The dialog worker never started under launchd: nohup
#                       exits with "can't detach from console" in a system
#                       daemon. Started as a plain background process instead
# v2.4.11 - 12/02/2026 - Encrypting showed up to three countdown windows that
#                       looked like progress but were timers, and one never
#                       closed (the wrong process was stopped). Now one notice:
#                       "Encryption started". HFS+ conversion shows a real
#                       working window. Summary only for more than one disk
#                     - The protection pass could make a disk read-only in the
#                       middle of encryption; a marker now holds it off
#                     - A disk whose encryption or conversion fails is made
#                       read-only again instead of being left writable
#                     - Compact notices; "N more disks waiting" in queued dialogs
#                     - Rescan only when a volume appeared, not after own remounts
# v2.4.12 - 12/02/2026 - HFS+ and ExFAT/FAT/NTFS disks never got a dialog: their
#                       disk identifier arrives as /dev/diskN and the queue
#                       rejected it. Identifiers are now stored without /dev/
#                     - A built-in SD card slot can eject a card and still report
#                       failure; eject is now judged by whether the card is
#                       still mounted, so the card is reported as unmounted
# v2.4.13 - 12/03/2026 - A failed encryption or conversion said the disk was
#                       "read-only again" without checking. The notice now
#                       states the measured result: read-only, taken offline,
#                       or not confirmed (stop writing and eject it)
#                     - "Taken offline" after a failed read-only mount is now
#                       checked: a disk still mounted is read back instead
#                     - After a failed conversion the disk is looked up again,
#                       because a partial conversion can change its identifier
#                     - The LaunchDaemon also runs when the exception file
#                       changes, and every 5 minutes instead of 15
#                     - The LaunchDaemon starts on mounts (StartOnMount) instead
#                       of watching /Volumes: launchd watches are recursive, so
#                       any write on any mounted volume re-ran it every 10 s
# v2.4.14 - 12/13/2026 - A Disk Encrypter Access exception was honoured until
#                       its expiry, however far ahead. Now honoured only if it
#                       expires within 61 minutes (the 60-minute maximum plus
#                       a minute); a record further out is ignored and logged
#                     - Expiry and current time are read as plain decimal
#                       numbers

## Managed Preferences
settingsPlist="/Library/Managed Preferences/com.custom.diskencrypter.plist"

## Lock for the protection pass (discover and make read-only)
LOCK_FILE="/var/run/diskencrypter.lock"
## Lock for the dialog worker, which asks users what to do one disk at a time.
## Protection never waits for a dialog: dialogs run in this separate process.
DIALOG_LOCK_FILE="/var/run/diskencrypter-dialogs.lock"
HELD_LOCKS=()

## This script's own path, used to start the dialog worker
SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

## Processed volumes tracking (avoids showing the same dialog twice within the cooldown)
STATE_DIR="/var/db/DiskEncrypter"
PROCESSED_VOLUMES_FILE="$STATE_DIR/processed-volumes.txt"
PENDING_FILE="$STATE_DIR/pending-dialogs.txt"
PENDING_LOCK="$STATE_DIR/.pending.lock"
## Volumes the dialog worker is encrypting right now, as "volumeID|workerPID"
ENCRYPTING_MARKER="$STATE_DIR/encrypting"
LEGACY_PROCESSED_FILES=("/var/tmp/diskencrypter_processed.txt" "/var/tmp/diskencrypter_processed.txt.tmp")
COOLDOWN_SECONDS=30  # Don't prompt again for a volume within 30 seconds

## Set when no console user is logged in: enforce read-only, skip dialogs
NO_CONSOLE_USER="no"

## Space-separated BSD identifiers whose read-only step failed in this run
READONLY_FAILED=" "

## Names of volumes taken offline (ejected or left unmounted) in this run
DISCONNECTED_VOLUMES=()

## A volume is often busy for a few seconds after it mounts (Spotlight, for
## example). Unmounting is retried for up to about 30 seconds.
READONLY_RETRY_ATTEMPTS=10
READONLY_RETRY_DELAY=3

## Enforcement failures are recorded here for inventory and support
ENFORCEMENT_STATUS_FILE="$STATE_DIR/last-enforcement-failure.txt"

###########################################
########## LOCK FILE FUNCTIONS ############
###########################################

# Takes a lock directory, waiting up to max_wait seconds. A lock whose owner
# is no longer running is stale and is removed. Age alone is not used: a
# protection pass can take minutes when disks are busy, and a dialog can stay
# open until it times out.
acquire_lock_dir() {
    local lock=$1 max_wait=$2 waited=0 owner
    while ! mkdir "$lock" 2>/dev/null; do
        owner=$(cat "$lock/pid" 2>/dev/null)
        if [[ "$owner" =~ ^[0-9]+$ ]] && kill -0 "$owner" 2>/dev/null; then
            (( waited >= max_wait )) && return 1
            sleep 1
            waited=$((waited + 1))
        elif [[ -z "$owner" ]] && (( waited < 2 )); then
            # Just created by another process that has not written its pid yet
            sleep 1
            waited=$((waited + 1))
        else
            rm -rf "$lock" 2>/dev/null
        fi
    done
    echo $$ > "$lock/pid"
    HELD_LOCKS+=("$lock")
    return 0
}

acquire_lock() {
    acquire_lock_dir "$LOCK_FILE" 3
}

# Releases only the locks this process took.
release_lock() {
    local lock
    for lock in "${HELD_LOCKS[@]}"; do
        [[ "$(cat "$lock/pid" 2>/dev/null)" == "$$" ]] && rm -rf "$lock" 2>/dev/null
    done
    HELD_LOCKS=()
}

###########################################
######### PROCESSED VOLUMES TRACKING ######
###########################################

# Cooldown state is root-only. It was previously kept in /var/tmp, which any
# local user can write to; nothing read from this file is trusted until it has
# been validated, and it never decides whether a volume is made read-only.

remove_legacy_tracking_files() {
    local legacy
    for legacy in "${LEGACY_PROCESSED_FILES[@]}"; do
        if [[ -L "$legacy" || -f "$legacy" ]]; then
            /bin/rm -f "$legacy" 2>/dev/null && log_debug "Removed legacy tracking file $legacy"
        fi
    done
}

prepare_state_dir() {
    if [[ -L "$STATE_DIR" ]]; then
        log_error "State directory $STATE_DIR is a symlink; refusing to use it"
        return 1
    fi
    if [[ ! -d "$STATE_DIR" ]]; then
        /bin/mkdir -m 700 "$STATE_DIR" 2>/dev/null || return 1
    fi
    [[ $EUID -eq 0 ]] && /usr/sbin/chown 0:0 "$STATE_DIR" 2>/dev/null
    /bin/chmod 700 "$STATE_DIR" 2>/dev/null

    local info owner mode
    info=$(/usr/bin/stat -f '%u %Lp' "$STATE_DIR" 2>/dev/null) || return 1
    owner=${info%% *}
    mode=${info##* }
    if [[ "$owner" != "$EUID" ]] || [[ ! "$mode" =~ ^[0-7]{3,4}$ ]] || (( (8#$mode & 8#077) != 0 )); then
        log_error "State directory $STATE_DIR has unsafe ownership or permissions ($info)"
        return 1
    fi
    return 0
}

# Prints the cooldown key for a BSD identifier: the Volume UUID when diskutil
# reports one, otherwise "bsd:<identifier>". BSD identifiers are reused when a
# disk is reconnected, so the UUID is preferred.
volume_tracking_key() {
    local bsd=$1 uuid
    uuid=$(diskutil info -plist "$bsd" 2>/dev/null | /usr/bin/plutil -extract VolumeUUID raw -o - - 2>/dev/null)
    if [[ "$uuid" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]; then
        echo "$uuid" | /usr/bin/tr '[:lower:]' '[:upper:]'
    elif [[ "$bsd" =~ ^disk[0-9]+(s[0-9]+)*$ ]]; then
        echo "bsd:$bsd"
    fi
}

# A tracking entry is "<key>|<epoch seconds>". Both fields are checked with a
# regular expression before any arithmetic: bash evaluates arithmetic operands
# as expressions, so an unchecked field could run commands.
valid_tracking_entry() {
    local key=$1 timestamp=$2 now=$3
    [[ "$key" =~ ^(bsd:disk[0-9]+(s[0-9]+)*|[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12})$ ]] || return 1
    [[ "$timestamp" =~ ^[0-9]{1,12}$ ]] || return 1
    (( 10#$timestamp <= now )) || return 1
    return 0
}

tracking_file_is_trusted() {
    [[ -f "$PROCESSED_VOLUMES_FILE" && ! -L "$PROCESSED_VOLUMES_FILE" ]] || return 1
    local info
    info=$(/usr/bin/stat -f '%u %Lp' "$PROCESSED_VOLUMES_FILE" 2>/dev/null) || return 1
    [[ "${info%% *}" == "$EUID" ]] || return 1
    [[ "${info##* }" == "600" ]] || return 1
    return 0
}

# Returns 0 when the volume was handled within the cooldown. Used only to avoid
# showing the same dialog twice; callers must already have made the volume
# read-only before asking.
is_recently_processed() {
    local volumeID=$1 key now vol timestamp age
    tracking_file_is_trusted || return 1
    key=$(volume_tracking_key "$volumeID")
    [[ -n "$key" ]] || return 1
    now=$(date +%s)

    while IFS='|' read -r vol timestamp; do
        valid_tracking_entry "$vol" "$timestamp" "$now" || continue
        if [[ "$vol" == "$key" ]]; then
            age=$(( now - 10#$timestamp ))
            if (( age < COOLDOWN_SECONDS )); then
                log_info "Volume $volumeID was handled ${age}s ago (within ${COOLDOWN_SECONDS}s cooldown), not prompting again"
                return 0
            fi
        fi
    done < "$PROCESSED_VOLUMES_FILE"

    return 1
}

mark_as_processed() {
    local volumeID=$1 key now vol timestamp temp_file
    key=$(volume_tracking_key "$volumeID")
    [[ -n "$key" ]] || return 0
    prepare_state_dir || return 0
    now=$(date +%s)

    temp_file=$(/usr/bin/mktemp "$STATE_DIR/.processed-volumes.XXXXXX") || return 0
    /bin/chmod 600 "$temp_file"

    if tracking_file_is_trusted; then
        while IFS='|' read -r vol timestamp; do
            valid_tracking_entry "$vol" "$timestamp" "$now" || continue
            [[ "$vol" == "$key" ]] && continue
            (( now - 10#$timestamp < COOLDOWN_SECONDS )) || continue
            printf '%s|%s\n' "$vol" "$timestamp" >> "$temp_file"
        done < "$PROCESSED_VOLUMES_FILE"
    fi

    printf '%s|%s\n' "$key" "$now" >> "$temp_file"
    if ! /bin/mv -f "$temp_file" "$PROCESSED_VOLUMES_FILE"; then
        /bin/rm -f "$temp_file"
        log_warn "Could not update cooldown state for $volumeID"
        return 0
    fi

    log_debug "Marked $volumeID ($key) as processed at $now"
}

###########################################
######### PENDING DIALOG QUEUE ############
###########################################

# Volumes that are protected and waiting for the user's decision, one per
# line: type|diskID|volumeID|volumeUUID|readOnlyFailed|volumeName
# The protection pass adds to it; the dialog worker takes from the front.

with_pending_lock() {
    local waited=0
    prepare_state_dir || return 1
    while ! mkdir "$PENDING_LOCK" 2>/dev/null; do
        if (( waited >= 10 )); then
            # A holder that died leaves the lock behind; the queue is tiny,
            # so 10 seconds is far longer than any real holder needs.
            rm -rf "$PENDING_LOCK" 2>/dev/null
            continue
        fi
        sleep 1
        waited=$((waited + 1))
    done
    "$@"
    local rc=$?
    rm -rf "$PENDING_LOCK" 2>/dev/null
    return $rc
}

valid_pending_entry() {
    [[ "$1" =~ ^(APFS|HFS|NonEncryptable)\|disk[0-9]+(s[0-9]+)*\|disk[0-9]+(s[0-9]+)*\|([0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12})?\|(yes|no)\|.+$ ]]
}

pending_file_is_trusted() {
    [[ -f "$PENDING_FILE" && ! -L "$PENDING_FILE" ]] || return 1
    local info
    info=$(/usr/bin/stat -f '%u %Lp' "$PENDING_FILE" 2>/dev/null) || return 1
    [[ "${info%% *}" == "$EUID" && "${info##* }" == "600" ]]
}

_pending_add() {
    local entry=$1 uuid=$2 volumeID=$3 line temp
    temp=$(/usr/bin/mktemp "$STATE_DIR/.pending.XXXXXX") || return 1
    /bin/chmod 600 "$temp"
    if pending_file_is_trusted; then
        while IFS= read -r line; do
            valid_pending_entry "$line" || continue
            # One entry per volume: drop an older entry for the same disk
            IFS='|' read -r _ _ v u _ _ <<< "$line"
            if [[ -n "$uuid" && "$u" == "$uuid" ]] || [[ -z "$uuid" && "$v" == "$volumeID" ]]; then
                continue
            fi
            printf '%s\n' "$line" >> "$temp"
        done < "$PENDING_FILE"
    fi
    printf '%s\n' "$entry" >> "$temp"
    /bin/mv -f "$temp" "$PENDING_FILE"
}

# pending_add TYPE DISKID VOLUMEID FAILED(yes|no) NAME
pending_add() {
    local type=$1 diskID=$2 volumeID=$3 failed=$4 name uuid entry
    # Discovery gives the physical disk of HFS+ and ExFAT/FAT/NTFS volumes as
    # /dev/diskN; the queue stores plain identifiers. In 2.4.11 the /dev/ form
    # was rejected, so those disks never got a dialog.
    diskID=${diskID#/dev/}
    volumeID=${volumeID#/dev/}
    name=$(printf '%s' "$5" | /usr/bin/tr -d '\r\n')
    uuid=$(volume_tracking_key "$volumeID")
    [[ "$uuid" == bsd:* ]] && uuid=""
    entry="$type|$diskID|$volumeID|$uuid|$failed|$name"
    if ! valid_pending_entry "$entry"; then
        log_warn "Not queuing a dialog for $volumeID: unexpected volume details"
        return 1
    fi
    with_pending_lock _pending_add "$entry" "$uuid" "$volumeID"
}

_pending_pop() {
    local line first="" temp
    pending_file_is_trusted || return 1
    temp=$(/usr/bin/mktemp "$STATE_DIR/.pending.XXXXXX") || return 1
    /bin/chmod 600 "$temp"
    while IFS= read -r line; do
        valid_pending_entry "$line" || continue
        if [[ -z "$first" ]]; then
            first=$line
        else
            printf '%s\n' "$line" >> "$temp"
        fi
    done < "$PENDING_FILE"
    /bin/mv -f "$temp" "$PENDING_FILE"
    [[ -n "$first" ]] || return 1
    printf '%s\n' "$first"
}

# Prints the next queued entry and removes it; returns 1 when the queue is empty.
pending_pop() {
    with_pending_lock _pending_pop
}

pending_count() {
    pending_file_is_trusted || { echo 0; return; }
    local n=0 line
    while IFS= read -r line; do
        valid_pending_entry "$line" && n=$((n + 1))
    done < "$PENDING_FILE"
    echo "$n"
}


###########################################
########## COMMAND LINE ARGUMENTS #########
###########################################

show_usage() {
    cat << EOF
Usage: $(basename "$0") [OPTIONS]

Monitors and enforces encryption on external drives.

OPTIONS:
    -d, --dry-run           Enable dry-run mode (no actual disk operations)
        --dialogs           Run the dialog worker (started by the script itself)
    -l, --log-level LEVEL   Set log level: 0=minimal, 1=normal, 2=verbose, 3=debug
    -h, --help              Show this help message

EXAMPLES:
    $(basename "$0")                    # Run with defaults
    $(basename "$0") --dry-run          # Test without making changes
    $(basename "$0") -l 2               # Run with verbose logging
    $(basename "$0") -d -l 3            # Dry-run with debug logging

NOTES:
    - Command-line arguments override plist settings
    - Without arguments, defaults from plist are used
    - Plist location: $settingsPlist

EOF
    exit 0
}

# Parse command-line arguments
DRY_RUN_CLI=""
LOG_LEVEL_CLI=""
DIALOG_MODE="no"

while [[ $# -gt 0 ]]; do
    case $1 in
        --dialogs)
            DIALOG_MODE="yes"
            shift
            ;;
        -d|--dry-run)
            DRY_RUN_CLI="yes"
            shift
            ;;
        -l|--log-level)
            if [[ -z "$2" ]] || ! [[ "$2" =~ ^[0-3]$ ]]; then
                echo "ERROR: --log-level requires a value between 0 and 3" >&2
                exit 1
            fi
            LOG_LEVEL_CLI="$2"
            shift 2
            ;;
        -h|--help)
            show_usage
            ;;
        *)
            echo "ERROR: Unknown option: $1" >&2
            echo "Use --help for usage information" >&2
            exit 1
            ;;
    esac
done

###########################################
############ DRY RUN SETTING ##############
###########################################
## Priority: 1) Command-line, 2) Plist, 3) Default
if [[ -n "$DRY_RUN_CLI" ]]; then
    DRY_RUN="$DRY_RUN_CLI"
else
    # PlistBuddy prints "File Doesn't Exist" to stdout when there is no
    # settings file; discard that so the log does not report "source: plist".
    DRY_RUN_RAW=$( /usr/libexec/PlistBuddy -c "Print :dryRun" "$settingsPlist" 2>/dev/null ) || DRY_RUN_RAW=""
    if [[ -z "$DRY_RUN_RAW" ]]; then
        DRY_RUN="no"
    else
        DRY_RUN="$DRY_RUN_RAW"
    fi
fi

## Verbose logging level
## 0 = minimal, 1 = normal, 2 = verbose, 3 = debug
## Priority: 1) Command-line, 2) Plist, 3) Default
if [[ -n "$LOG_LEVEL_CLI" ]]; then
    LOG_LEVEL="$LOG_LEVEL_CLI"
else
    LOG_LEVEL_RAW=$( /usr/libexec/PlistBuddy -c "Print :logLevel" "$settingsPlist" 2>/dev/null ) || LOG_LEVEL_RAW=""
    if ! [[ "$LOG_LEVEL_RAW" =~ ^[0-3]$ ]]; then
        LOG_LEVEL_RAW=""
        LOG_LEVEL=1
    else
        LOG_LEVEL="$LOG_LEVEL_RAW"
    fi
fi

###########################################
############ LOGGING FUNCTIONS ############
###########################################

# Get current timestamp in ISO 8601 format
get_timestamp() {
    date +"%Y-%m-%d %H:%M:%S"
}

# Errors and warnings go to both logs: stderr is the error log, and stdout
# keeps the main log readable on its own. Inside $( ), callers must redirect
# these to stderr so the message is not captured as a value.
log_error() {
    echo "[$(get_timestamp)] ERROR: $*" >&2
    echo "[$(get_timestamp)] ERROR: $*"
    logger -p user.error "DiskEncrypter [ERROR]: $*"
}

log_warn() {
    echo "[$(get_timestamp)] WARNING: $*" >&2
    echo "[$(get_timestamp)] WARNING: $*"
    logger -p user.warning "DiskEncrypter [WARN]: $*"
}

log_info() {
    if [[ $LOG_LEVEL -ge 1 ]]; then
        echo "[$(get_timestamp)] INFO: $*"
        logger -p user.info "DiskEncrypter [INFO]: $*"
    fi
}

log_verbose() {
    if [[ $LOG_LEVEL -ge 2 ]]; then
        echo "[$(get_timestamp)] VERBOSE: $*"
        logger -p user.notice "DiskEncrypter [VERBOSE]: $*"
    fi
}

log_debug() {
    if [[ $LOG_LEVEL -ge 3 ]]; then
        echo "[$(get_timestamp)] DEBUG: $*"
        logger -p user.debug "DiskEncrypter [DEBUG]: $*"
    fi
}

log_operation() {
    local operation=$1
    shift
    if [[ "$DRY_RUN" == "yes" ]]; then
        echo "[DRY RUN] Would execute: $operation $*"
        logger "DiskEncrypter [DRY RUN]: Would execute: $operation $*"
    else
        log_info "Executing: $operation"
        log_debug "Full command: $operation $*"
    fi
}

EXCEPTION_STATE_FILE="/var/db/DiskEncrypter/active-exception.plist"
# Disk Encrypter Access grants at most 60 minutes. A record that expires
# further ahead than that, plus a minute for clock steps, is not honoured.
EXCEPTION_MAX_REMAINING_SECONDS=3660

# Status and expiry of an exception record allow writing now:
# activating or active, expiry in the future and no more than
# EXCEPTION_MAX_REMAINING_SECONDS away. Arguments: status, expiresAtEpoch, now.
exception_window_is_open() {
    local status=$1 expiresAt=$2 now=$3
    [[ "$status" == "activating" ]] || [[ "$status" == "active" ]] || return 1
    [[ "$expiresAt" =~ ^[0-9]{1,12}$ ]] || return 1
    [[ "$now" =~ ^[0-9]{1,12}$ ]] || return 1
    # 10# reads leading zeros as decimal, not octal
    expiresAt=$((10#$expiresAt))
    now=$((10#$now))
    [[ $now -lt $expiresAt ]] || return 1
    if [[ $((expiresAt - now)) -gt $EXCEPTION_MAX_REMAINING_SECONDS ]]; then
        log_warn "Ignoring Disk Encrypter Access exception: it expires more than $EXCEPTION_MAX_REMAINING_SECONDS seconds from now"
        return 1
    fi
    return 0
}

# A valid exception is root-owned, time-limited, and matched by stable Volume UUID.
# BSD identifiers such as disk4s1 are deliberately not trusted as identity.
is_volume_write_exception_active() {
    local volumeID=$1
    [[ -f "$EXCEPTION_STATE_FILE" ]] || return 1

    local owner mode
    owner=$(stat -f %u "$EXCEPTION_STATE_FILE" 2>/dev/null)
    mode=$(stat -f %Lp "$EXCEPTION_STATE_FILE" 2>/dev/null)
    if [[ "$owner" != "0" ]] || [[ "$mode" != "600" ]]; then
        log_warn "Ignoring unsafe Disk Encrypter Access state file ownership or permissions"
        return 1
    fi

    local volumeUUID exceptionUUID expiresAt status now
    volumeUUID=$(diskutil info -plist "$volumeID" 2>/dev/null | plutil -extract VolumeUUID raw -o - - 2>/dev/null)
    exceptionUUID=$(plutil -extract volumeUUID raw -o - "$EXCEPTION_STATE_FILE" 2>/dev/null)
    expiresAt=$(plutil -extract expiresAtEpoch raw -o - "$EXCEPTION_STATE_FILE" 2>/dev/null)
    status=$(plutil -extract status raw -o - "$EXCEPTION_STATE_FILE" 2>/dev/null)
    now=$(date +%s)

    [[ -n "$volumeUUID" ]] && [[ -n "$exceptionUUID" ]] || return 1
    exception_window_is_open "$status" "$expiresAt" "$now" || return 1

    volumeUUID=$(echo "$volumeUUID" | tr '[:lower:]' '[:upper:]')
    exceptionUUID=$(echo "$exceptionUUID" | tr '[:lower:]' '[:upper:]')
    if [[ "$volumeUUID" == "$exceptionUUID" ]]; then
        log_warn "Skipping read-only enforcement for $volumeID: active timed Disk Encrypter Access exception"
        return 0
    fi
    return 1
}

###########################################
############ GLOBAL TRACKING ###############
###########################################

# Array to track all encrypted volumes in this session
declare -a ENCRYPTED_VOLUMES=()

# Function to add encrypted volume to tracking array
track_encrypted_volume() {
    local volumeName=$1
    local volumeID=$2
    local volumeType=$3
    ENCRYPTED_VOLUMES+=("$volumeName|$volumeID|$volumeType")
    # The dialog worker handles each disk in a subshell; record it on disk too
    [[ -n "$WORKER_SUMMARY_FILE" ]] && printf '%s\n' "$volumeName|$volumeID|$volumeType" >> "$WORKER_SUMMARY_FILE"
    log_debug "Added to tracking: $volumeName ($volumeID) [$volumeType]"
}

# Function to show summary dialog of all encrypted volumes
show_encryption_summary() {
    local count=${#ENCRYPTED_VOLUMES[@]}

    if [[ $count -eq 0 ]]; then
        return
    fi

    log_info "Showing encryption summary for $count volume(s)"

    # Build summary message
    local summaryMessage=""
    if [[ $count -eq 1 ]]; then
        summaryMessage="The following volume was encrypted during this session:\\n\\n"
    else
        summaryMessage="The following $count volumes were encrypted during this session:\\n\\n"
    fi

    # Add each encrypted volume to the message
    for entry in "${ENCRYPTED_VOLUMES[@]}"; do
        IFS='|' read -r volName volID volType <<< "$entry"
        summaryMessage+="• \"$volName\" ($volID)\\n  Type: $volType\\n\\n"
    done

    summaryMessage+="All encryption processes are running in the background and will complete shortly."

    # Show summary dialog
    if [[ "$DRY_RUN" != "yes" ]] && [[ -f "$notificationApp" ]]; then
        runDialogAsUser \
            --title "Encryption Summary" \
            --message "$summaryMessage" \
            --icon "$iconPath" \
            --button1text "OK" \
            --timer 15
    else
        log_info "ENCRYPTION SUMMARY:"
        for entry in "${ENCRYPTED_VOLUMES[@]}"; do
            IFS='|' read -r volName volID volType <<< "$entry"
            log_info "  - \"$volName\" ($volID) [$volType]"
        done
    fi
}

###########################################
############ SETTINGS FUNCTIONS ###########
###########################################

readSetting() {
    local key=$1
    local defaultValue=$2

    if ! value=$( /usr/libexec/PlistBuddy -c "Print :$key" "$settingsPlist" 2>/dev/null ); then
        value="$defaultValue"
    fi
    echo "$value"
}

# Prints the icon to use: the configured one if it is an SF Symbol or an
# existing file, otherwise the fallback symbol.
resolve_dialog_icon() {
    local icon=$1 fallback=$2
    if [[ "$icon" == SF=* ]] || [[ -f "$icon" ]]; then
        printf '%s' "$icon"
    else
        log_warn "Dialog icon not found at $icon; using $fallback" >&2
        printf '%s' "$fallback"
    fi
}

readSettingsFile(){
    log_debug "Reading settings from $settingsPlist"

    ## USER NOTIFICATION SETTINGS
    notifyUser=$( readSetting notifyUser "yes" )
    notifyUserHint=$( readSetting notifyUserHint "yes" )
    downloadSwiftDialog=$( readSetting downloadSwiftDialog "no" )
    notificationApp=$( readSetting notificationApp "/usr/local/bin/dialog" )

    ## swiftDialog Customization
    companyName=$( readSetting companyName "Jamf" )
    # Apple moves icon files between macOS releases (FileVaultIcon.icns, the
    # old default, no longer exists), and swiftDialog then shows a generic
    # speech bubble. A missing file falls back to an SF Symbol, which
    # swiftDialog draws itself.
    iconPath=$( resolve_dialog_icon \
        "$( readSetting iconPath "/System/Library/Extensions/IOStorageFamily.kext/Contents/Resources/External.icns" )" \
        "SF=externaldrive.fill.badge.exclamationmark,colour=auto" )
    # ExFAT/FAT/NTFS disks are often camera cards: that dialog shows an SD card.
    iconPathNonEncryptable=$( resolve_dialog_icon \
        "$( readSetting iconPathNonEncryptable "SF=sdcard.fill,colour=orange" )" \
        "SF=sdcard.fill,colour=orange" )
    batteryIconPath=$( readSetting batteryIconPath "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/AlertStopIcon.icns")

    ## General text section
    title=$( readSetting title "Unencrypted Removable Media Device detected" )
    subTitleBattery=$( readSetting subTitleBattery "The Mac is not connected to AC Power and therefore the removable media device can't be encrypted, plug in the AC adapter and try again")
    batteryExitMainButton=$( readSetting batteryExitMainButton "Quit" )
    subTitlePassword=$( readSetting subTitlePassword "To write files to this disk, enter a password below and click **Encrypt**.\n\n- **Keep Read-Only:** close this message and keep using the disk as it is.\n- **Eject:** remove the disk safely.\n\n⚠️ **Store the password safely.** If it is lost, the data can't be recovered." )
    mainButtonLabelPassword=$( readSetting mainButtonLabelPassword "Encrypt" )
    subTitleConversion=$( readSetting subTitleConversion "To write files to this disk, enter a password below and click **Encrypt**. It is converted to APFS first, keeping its files, then encrypted. Back up important files before you start.\n\n- **Keep Read-Only:** close this message and keep using the disk as it is.\n- **Eject:** remove the disk safely.\n\n⚠️ **Store the password safely.** If it is lost, the data can't be recovered." )
    mainButtonLabelConversion=$( readSetting mainButtonLabelConversion "Encrypt" )

    # New v2.4 settings for non-APFS/HFS disks
    subTitleNonEncryptable=$( readSetting subTitleNonEncryptable "This disk type can't be encrypted without erasing everything on it, so encryption isn't offered here.\n\n- **Keep Read-Only:** close this message and keep using the disk as it is.\n- **Eject:** remove the disk safely." )
    forceUnmountOnFailure=$( readSetting forceUnmountOnFailure "no" )
    # Seconds before an unanswered dialog closes (as Keep Read-Only); 0 = never
    dialogTimeoutSeconds=$( readSetting dialogTimeoutSeconds "900" )
    [[ "$dialogTimeoutSeconds" =~ ^[0-9]+$ ]] || dialogTimeoutSeconds=900
    disconnectedMessage=$( readSetting disconnectedMessage "### Disk unmounted to protect your data\n\nThis disk couldn't be made read-only, so it was unmounted. Nothing was written to it. Unplug it and plug it back in to try again." )
    stillWritableMessage=$( readSetting stillWritableMessage "### This disk is still writable\n\nAnother app is still using it, so it couldn't be made read-only. Quit apps that use this disk, then eject it and plug it back in." )
    headingReadOnly=$( readSetting headingReadOnly "Mounted read-only to protect your data" )
    headingReadOnlyFailed=$( readSetting headingReadOnlyFailed "Could not make this disk read-only" )
    noteReadOnlyFailed=$( readSetting noteReadOnlyFailed "Files on this disk can still be changed, usually because another app is using it. Choose **Keep Read-Only** to try again, or **Eject** it and plug it back in." )
    secondaryButtonLabelNonEncryptable=$( readSetting secondaryButtonLabelNonEncryptable "Keep Read-Only" )
    exitButtonLabelNonEncryptable=$( readSetting exitButtonLabelNonEncryptable "Eject" )

    exitButtonLabel=$( readSetting exitButtonLabel "Eject" )

    ## Password text and REGEX requirements
    secondTitlePassword=$( readSetting secondTitlePassword "Enter the password you want to use to encrypt the removable media" )
    placeholderPassword=$( readSetting placeholderPassword "Enter password here" )
    secondTitlePasswordConfirm=$( readSetting secondTitlePasswordConfirm "Confirm the password" )
    placeholderPasswordConfirm=$( readSetting placeholderPasswordConfirm "Enter the same password again" )
    hintContainsPasswordMessage=$( readSetting hintContainsPasswordMessage "### Hint not saved\n\nThe hint contained the password, and anyone holding the disk can read its hint. The disk is being encrypted without a hint." )
    encryptionStartedMessage=$( readSetting encryptionStartedMessage "### Encryption started\n\n**{name}** is being encrypted in the background. You can keep using it while that finishes; a large disk can take a while." )
    # Failure headings say only what failed; the measured protection result is
    # added when the notice is shown (recover_after_failed_operation).
    defaultEncryptionFailedMessage="### Encryption did not complete\n\n**{name}** could not be encrypted. Plug it back in to try again."
    encryptionFailedMessage=$( readSetting encryptionFailedMessage "$defaultEncryptionFailedMessage" )
    conversionWorkingMessage=$( readSetting conversionWorkingMessage "### Converting to APFS\n\n**{name}** is being converted to APFS, keeping its files. Encryption starts as soon as this finishes. Don't unplug the disk." )
    defaultConversionFailedMessage="### Conversion did not complete\n\n**{name}** could not be converted to APFS, so it was not encrypted."
    conversionFailedMessage=$( readSetting conversionFailedMessage "$defaultConversionFailedMessage" )
    workingButtonLabel=$( readSetting workingButtonLabel "Hide" )
    passwordMismatchMessage=$( readSetting passwordMismatchMessage "### Passwords didn't match\n\nThe disk was not encrypted and stays read-only. Plug it back in to try again." )
    secondaryButtonLabelPassword=$( readSetting secondaryButtonLabelPassword "Keep Read-Only" )
    passwordRegex=$( readSetting passwordRegex "^.{8,}$" )
    passwordRegexErrorMessage=$( readSetting passwordRegexErrorMessage "The password must be at least 8 characters." )

    ## Hint text and REGEX requirements
    subTitleHint=$( readSetting subTitleHint "Optionally you can specify a hint, a password hint is a sort of reminder that helps the user remember their password." )
    mainButtonLabelHint=$( readSetting mainButtonLabelHint "Encrypt" )
    secondaryButtonLabelHint=$( readSetting secondaryButtonLabelHint "Encrypt w/o hint" )
    secondTitleHint=$( readSetting secondTitleHint "Enter the hint you want to set" )
    placeholderHint=$( readSetting placeholderHint "Enter hint here" )
    hintRegex=$( readSetting hintRegex "^.{6,}$" )
    hintRegexErrorMessage=$( readSetting hintRegexErrorMessage "The provided hint does not meet the requirements, please use a hint that contains at least 6 characters" )

    ## Progress bar text

    log_verbose "Settings loaded: notifyUser=$notifyUser, DRY_RUN=$DRY_RUN, LOG_LEVEL=$LOG_LEVEL"
}

###########################################
############ UTILITY FUNCTIONS ############
###########################################

cleanup() {
    log_debug "Cleaning up sensitive data from memory"
    unset Password
    unset Passphrase
    release_lock
}

trap cleanup EXIT

checkFullDiskAccess() {
    log_verbose "Checking for Full Disk Access permission"
    if ! diskutil list >/dev/null 2>&1; then
        log_error "This script requires Full Disk Access permission"
        exit 1
    fi
    log_verbose "Full Disk Access permission verified"
}

installSwiftDialog() {
    # swiftDialog is normally deployed and managed by MDM. Downloading it here is
    # off by default (downloadSwiftDialog=no) and kept only as a fallback.
    if [[ "$downloadSwiftDialog" == "yes" ]] && [[ ! -f "$notificationApp" ]]; then

        log_info "swiftDialog not installed, downloading and installing"

        local expectedDialogTeamID="PWA5E9TQ59"
        local workDir pkgPath LOCATION teamID assessment

        log_verbose "Fetching latest swiftDialog release URL"
        LOCATION=$(/usr/bin/curl --fail --silent --show-error --location --proto-redir '=https' --proto '=https' --max-time 30 \
            https://api.github.com/repos/bartreardon/swiftDialog/releases/latest \
            | grep browser_download_url | grep '\.pkg' | grep -v debug | awk '{ print $2 }' | sed 's/,$//' | sed 's/"//g' | head -1)

        if [[ ! "$LOCATION" =~ ^https://github\.com/(bartreardon|swiftDialog)/swiftDialog/releases/download/[^[:space:]]+\.pkg$ ]]; then
            log_error "Failed to get a valid swiftDialog download URL"
            return 1
        fi

        log_debug "Download URL: $LOCATION"

        if [[ "$DRY_RUN" == "yes" ]]; then
            log_operation "curl" "--fail --proto =https -L $LOCATION -o <private temp dir>/swiftDialog.pkg"
            log_operation "installer" "-pkg <private temp dir>/swiftDialog.pkg -target /"
            return 0
        fi

        # A private directory created by mktemp, not a fixed path in /tmp:
        # nobody else can create, replace or rewrite the package between the
        # signature check and the install.
        workDir=$(/usr/bin/mktemp -d /private/tmp/diskencrypter-swiftdialog.XXXXXX) || return 1
        /bin/chmod 700 "$workDir"
        pkgPath="$workDir/swiftDialog.pkg"

        log_verbose "Downloading swiftDialog package"
        if ! /usr/bin/curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
                --max-time 300 "$LOCATION" -o "$pkgPath"; then
            log_error "Failed to download swiftDialog"
            /bin/rm -rf "$workDir"
            return 1
        fi

        log_verbose "Verifying package signature"
        if ! assessment=$(/usr/sbin/spctl -a -vv -t install "$pkgPath" 2>&1); then
            log_error "swiftDialog package was rejected by Gatekeeper"
            /bin/rm -rf "$workDir"
            return 1
        fi
        teamID=$(echo "$assessment" | awk '/origin=/ {print $NF }' | tr -d '()')

        if [[ "$teamID" != "$expectedDialogTeamID" ]]; then
            log_error "swiftDialog Team ID verification failed. Expected: $expectedDialogTeamID, Got: $teamID"
            /bin/rm -rf "$workDir"
            return 1
        fi

        log_info "swiftDialog Team ID verification succeeded (TeamID: $teamID)"
        if ! /usr/sbin/installer -pkg "$pkgPath" -target /; then
            log_error "swiftDialog installation failed"
            /bin/rm -rf "$workDir"
            return 1
        fi

        log_verbose "Cleaning up swiftDialog download"
        /bin/rm -rf "$workDir"
    else
        log_debug "swiftDialog download not needed or disabled (notificationApp=$notificationApp)"
    fi
    return 0
}

# Prints the value of one text field from swiftDialog --json output.
# The JSON arrives on standard input, so the value never appears in a process
# argument list, and the field title is matched exactly rather than as a
# pattern. Parsing JSON replaces splitting on " : ", which cut short any
# password that contained that sequence.
dialog_text_value() {
    local json=$1 field=$2
    printf '%s' "$json" | /usr/bin/osascript -l JavaScript -e '
        ObjC.import("Foundation");
        function run(argv) {
            var data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
            var text = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
            if (!text) { return ""; }
            var parsed;
            try { parsed = JSON.parse(text.js); } catch (error) { return ""; }
            var value = parsed ? parsed[argv[0]] : undefined;
            return (typeof value === "string") ? value : "";
        }' "$field" 2>/dev/null
}

# Prints the password only when both fields match. Runs inside $( ), so all
# logging and dialogs here go to stderr or /dev/null, never stdout.
readPasswordFromDialog() {
    local json=$1 first second
    first=$(dialog_text_value "$json" "$secondTitlePassword")
    second=$(dialog_text_value "$json" "$secondTitlePasswordConfirm")
    if [[ -z "$first" ]]; then
        return 0
    fi
    if [[ "$first" != "$second" ]]; then
        log_warn "Password and confirmation did not match; volume left read-only" >&2
        show_notice "$passwordMismatchMessage"
        return 0
    fi
    printf '%s' "$first"
}

# True when the hint contains the password, ignoring case. A hint can be read
# by anyone holding the disk without unlocking it. Values go through tr's
# standard input, never its arguments.
hint_contains_password() {
    local hint=$1 password=$2 h p
    [[ -n "$hint" && -n "$password" ]] || return 1
    h=$(printf '%s' "$hint" | /usr/bin/tr '[:upper:]' '[:lower:]')
    p=$(printf '%s' "$password" | /usr/bin/tr '[:upper:]' '[:lower:]')
    [[ "$h" == *"$p"* ]]
}

readonly_failed() {
    [[ "$READONLY_FAILED" == *" $1 "* ]]
}

# Builds the main text shared by the three disk dialogs: the disk on one line,
# a heading that says whether it really is read-only, then the explanation
# and choices from settings. swiftDialog renders this as Markdown.
build_disk_message() {
    local volumeName=$1 volumeID=$2 format=$3 body=$4 status
    if readonly_failed "$volumeID"; then
        status="### ⚠️ $headingReadOnlyFailed\n\n$noteReadOnlyFailed"
    else
        status="### $headingReadOnly"
    fi
    local waiting=""
    if [[ "${DISKS_WAITING:-}" =~ ^[1-9][0-9]*$ ]]; then
        if (( DISKS_WAITING == 1 )); then
            waiting="\n\n*1 more disk is waiting after this one.*"
        else
            waiting="\n\n*$DISKS_WAITING more disks are waiting after this one.*"
        fi
    fi
    printf '%s' "**\"$volumeName\"**  ·  $format  ·  $volumeID\n\n$status\n\n$body$waiting"
}

# Puts a volume name into a message's {name} placeholder.
fill_name() {
    printf '%s' "${1//\{name\}/\"$2\"}"
}

# A small message window with an OK button. It waits for OK, or closes by
# itself after the given seconds (default 60).
show_notice() {
    runDialogAsUser --title "$title" --message "$1" --icon "$iconPath" \
        --button1text "OK" --timer "${2:-60}" --hidetimerbar \
        --width 620 --height 300 >/dev/null 2>&1
}

# A window shown while a slow step runs, with a moving progress bar. It does
# not wait; stop_working_notice closes it. The unique command-file path only
# identifies this window's process: nothing is ever written to it.
start_working_notice() {
    WORKING_TOKEN="/private/tmp/diskencrypter-working-$$-$RANDOM$RANDOM"
    runDialogAsUser --title "$title" --message "$1" --icon "$iconPath" \
        --progress --button1text "$workingButtonLabel" \
        --commandfile "$WORKING_TOKEN" --timer 7200 --hidetimerbar \
        --width 620 --height 320 >/dev/null 2>&1 &
}

stop_working_notice() {
    [[ -n "$WORKING_TOKEN" ]] || return 0
    /usr/bin/pkill -f -- "--commandfile $WORKING_TOKEN" 2>/dev/null
    WORKING_TOKEN=""
}

# While the dialog worker encrypts a disk, the disk is briefly writable and
# the remount starts a protection pass. The marker keeps that pass from
# making it read-only in the middle of encryption.
mark_encrypting() {
    prepare_state_dir || return 0
    printf '%s|%s\n' "$1" "$$" >> "$ENCRYPTING_MARKER"
    /bin/chmod 600 "$ENCRYPTING_MARKER" 2>/dev/null
}

clear_encrypting() {
    /bin/rm -f "$ENCRYPTING_MARKER" 2>/dev/null
}

is_being_encrypted() {
    local vol pid
    [[ -f "$ENCRYPTING_MARKER" && ! -L "$ENCRYPTING_MARKER" ]] || return 1
    while IFS='|' read -r vol pid; do
        [[ "$vol" == "$1" && "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && return 0
    done < "$ENCRYPTING_MARKER"
    return 1
}

runDialogAsUser() {
    # Run swiftDialog in the logged-in user's GUI session
    # This is critical when running as root via LaunchDaemon

    # Every dialog stays above other windows and opens centred: swiftDialog
    # has no Dock icon, so a covered dialog is easy to miss. Unless the caller
    # set its own timer, it closes after dialogTimeoutSeconds; an unanswered
    # dialog then counts as Keep Read-Only, which is the safe outcome.
    local extra=(--ontop --position center)
    case " $* " in
        *" --timer "*) ;;
        *) [[ "$dialogTimeoutSeconds" =~ ^[1-9][0-9]*$ ]] && extra+=(--timer "$dialogTimeoutSeconds" --hidetimerbar) ;;
    esac

    if [[ -n "$loggedInUserUID" ]]; then
        # Use launchctl asuser to run in user's GUI session
        /bin/launchctl asuser "$loggedInUserUID" sudo -u "$loggedInUser" "$notificationApp" "$@" "${extra[@]}"
    else
        # Fallback to simple sudo -u
        /usr/bin/sudo -u "$loggedInUser" "$notificationApp" "$@" "${extra[@]}"
    fi
}

checkACPower() {
    log_verbose "Checking power source status"
    if [[ $(pmset -g ps | head -1) =~ "AC Power" ]]; then
        log_info "Device is connected to AC Power, proceeding"
        return 0
    else
        log_warn "Device is connected to battery and not charging, exiting"
        if [[ "$notifyUser" == "yes" ]] && [[ -f "$notificationApp" ]]; then
            runDialogAsUser --title "$title" --message "$subTitleBattery" --button1text "$batteryExitMainButton" --icon "$batteryIconPath"
        fi
        return 1
    fi
}

###########################################
############ DISK OPERATIONS ##############
###########################################

# Writes one line describing the latest enforcement failure, so inventory
# scripts can report it. Contains no volume name or user data.
record_enforcement_failure() {
    local volumeID=$1 reason=$2 key temp_file
    [[ "$DRY_RUN" == "yes" ]] && return 0
    prepare_state_dir || return 0
    key=$(volume_tracking_key "$volumeID")
    temp_file=$(/usr/bin/mktemp "$STATE_DIR/.last-enforcement-failure.XXXXXX") || return 0
    /bin/chmod 644 "$temp_file"
    printf 'time=%s;volume=%s;reason=%s\n' \
        "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "${key:-unknown}" "$reason" > "$temp_file"
    /bin/mv -f "$temp_file" "$ENFORCEMENT_STATUS_FILE" || /bin/rm -f "$temp_file"
}

# Tries to unmount one volume, waiting out short "busy" periods. diskutil
# names the program that blocked each attempt, and that goes in the log.
unmount_volume_with_retries() {
    local vol=$1 attempt output
    for (( attempt = 1; attempt <= READONLY_RETRY_ATTEMPTS; attempt++ )); do
        if output=$(diskutil unmount "$vol" 2>&1); then
            (( attempt > 1 )) && log_info "Unmounted $vol on attempt $attempt"
            return 0
        fi
        log_info "Unmount attempt $attempt of $READONLY_RETRY_ATTEMPTS for $vol refused: $(printf '%s' "$output" | /usr/bin/tr '\n' ' ' | /usr/bin/cut -c1-240)"
        (( attempt < READONLY_RETRY_ATTEMPTS )) && sleep "$READONLY_RETRY_DELAY"
    done
    return 1
}

# Makes one volume read-only, failing closed.
#   0  verified read-only
#   1  still mounted writable: nothing non-destructive worked
#   2  taken offline (ejected, or left unmounted): protected, nothing to ask
# A forced unmount is used only when forceUnmountOnFailure is "yes", because
# it can cut off a file being written; the default is "no".
# Prints the volume's mount point, or nothing when it is not mounted or gone.
volume_mount_point() {
    diskutil info -plist "$1" 2>/dev/null | /usr/bin/plutil -extract MountPoint raw -o - - 2>/dev/null
}

# True when the volume is no longer mounted. Two signals must agree: diskutil
# reports no mount point, and the mount table no longer lists the folder it
# was mounted on. One failed lookup alone never counts as "unmounted".
volume_gone_from() {
    local vol=$1 previousMountPoint=$2
    [[ -z "$(volume_mount_point "$vol")" ]] || return 1
    [[ -z "$previousMountPoint" ]] && return 0
    ! /sbin/mount | /usr/bin/grep -qF " on $previousMountPoint ("
}

mountReadOnly() {
    local VolumeID=$1
    local volumeName=$2

    log_info "Auto-mounting volume as read-only: $VolumeID ($volumeName)"
    log_operation "diskutil unmount" "$VolumeID"
    log_operation "diskutil mount readOnly" "$VolumeID"
    [[ "$DRY_RUN" == "yes" ]] && return 0

    # Where it is mounted now, so "gone" can be checked against the mount table.
    local mountedAt
    mountedAt=$(volume_mount_point "$VolumeID")

    # Unmount only this volume; unmountDisk would also unmount its siblings.
    if ! unmount_volume_with_retries "$VolumeID"; then
        record_enforcement_failure "$VolumeID" "busy: could not unmount"
        [[ -z "$mountedAt" ]] && mountedAt=$(volume_mount_point "$VolumeID")
        # Judge the eject by its result, not its exit code: a built-in SD card
        # slot can eject the card and still report a failure.
        diskutil eject "$VolumeID" >/dev/null 2>&1
        if volume_gone_from "$VolumeID" "$mountedAt"; then
            log_warn "Ejected $VolumeID ($volumeName): it could not be made read-only"
            DISCONNECTED_VOLUMES+=("$volumeName")
            return 2
        fi
        if [[ "$forceUnmountOnFailure" == "yes" ]] && diskutil unmount force "$VolumeID" >/dev/null 2>&1; then
            log_warn "Force-unmounted $VolumeID ($volumeName) because forceUnmountOnFailure is yes"
        else
            log_error "Could not unmount $VolumeID ($volumeName) after $READONLY_RETRY_ATTEMPTS attempts or eject it; it is still writable"
            return 1
        fi
    fi

    if ! diskutil mount readOnly "$VolumeID"; then
        # A failed command is not proof either: something may have mounted it
        # again. Only a volume that is really gone counts as taken offline.
        if volume_gone_from "$VolumeID" "$mountedAt"; then
            log_warn "Left $VolumeID ($volumeName) unmounted: the read-only mount failed, so nothing can be written to it"
            record_enforcement_failure "$VolumeID" "left unmounted: read-only mount failed"
            DISCONNECTED_VOLUMES+=("$volumeName")
            return 2
        fi
        log_warn "The read-only mount of $VolumeID ($volumeName) failed but it is still mounted; reading its state back"
    fi

    # A successful command is not proof: read the mount state back.
    local writable
    writable=$(diskutil info -plist "$VolumeID" 2>/dev/null | /usr/bin/plutil -extract WritableVolume raw -o - - 2>/dev/null)
    if [[ "$writable" != "false" ]]; then
        log_error "$VolumeID ($volumeName) is not confirmed read-only after mounting (WritableVolume=${writable:-unknown})"
        record_enforcement_failure "$VolumeID" "not confirmed read-only"
        local mountedNow
        mountedNow=$(volume_mount_point "$VolumeID")
        if unmount_volume_with_retries "$VolumeID" && volume_gone_from "$VolumeID" "${mountedNow:-$mountedAt}"; then
            log_warn "Left $VolumeID ($volumeName) unmounted because it mounted writable"
            DISCONNECTED_VOLUMES+=("$volumeName")
            return 2
        fi
        return 1
    fi

    log_info "Verified $VolumeID ($volumeName) is mounted read-only"
    return 0
}

# After a failed encryption or conversion the volume was left writable for
# the operation: protect it again, then tell the user what was measured, not
# what was hoped. Returns mountReadOnly's result (0, 1 or 2).
#   $3 the failure message setting, $4 its default
recover_after_failed_operation() {
    local vol=$1 name=$2 message=$3 defaultMessage=$4 rc ending
    mountReadOnly "$vol" "$name"; rc=$?
    case "$rc" in
        0) ending="It is read-only again." ;;
        2) ending="It was taken offline to protect it. Unplug it and plug it back in to use it read-only." ;;
        *) ending="Read-only protection could not be confirmed. Stop writing to it and eject it."
           log_error "Protection not confirmed for $vol ($name) after a failed operation"
           record_enforcement_failure "$vol" "not confirmed after failed operation" ;;
    esac
    # Settings written for older versions may claim "read-only again". Use
    # them only when that is true; otherwise show the default heading.
    if [[ "$message" == *"read-only again"* ]]; then
        if (( rc == 0 )); then
            ending=""
        else
            log_warn "The custom failure message says read-only again, which is not true for $vol; showing the default message"
            message=$defaultMessage
        fi
    fi
    log_info "Failure notice for $vol ($name): protection result $rc"
    show_notice "$(fill_name "$message" "$name")${ending:+\n\n$ending}" 300
    return "$rc"
}

# A partial APFS conversion can leave the volume under a new container, so the
# old identifier may name a physical store, not the volume. Sets
# PROTECT_VOLUME_ID to the identifier to protect: the converted volume when a
# container exists. (A variable, not output: the log functions print to stdout.)
volume_after_failed_conversion() {
    local diskID=$1 volumeID=$2 container
    container=$(diskutil list "$diskID" 2>/dev/null | /usr/bin/grep -o 'Container disk[0-9]*' | /usr/bin/awk 'NR==1 {print $2}')
    PROTECT_VOLUME_ID=$volumeID
    if [[ -n "$container" ]]; then
        log_warn "Conversion of $volumeID failed but left APFS container $container; protecting ${container}s1"
        PROTECT_VOLUME_ID="${container}s1"
    fi
}

# After a dialog for a volume that could not be made read-only, try once more:
# the program holding it is often finished by then.
retry_read_only_if_failed() {
    local vol=$1 name=$2
    readonly_failed "$vol" || return 0
    [[ "$DRY_RUN" == "yes" ]] && return 0
    log_info "Trying again to make $vol ($name) read-only"
    mountReadOnly "$vol" "$name"
    case $? in
        0) READONLY_FAILED=${READONLY_FAILED// $vol / } ;;
        2) show_notice "$disconnectedMessage\n\n**\"$name\"**" & ;;
        *) show_notice "$stillWritableMessage\n\n**\"$name\"**" & ;;
    esac
}

processAPFSDisk() {
    local DiskID=$1
    local VolumeID=$2
    local volumeName=$3

    log_info "Processing APFS disk: $DiskID (Volume: $VolumeID, Name: '$volumeName')"

    # Install swiftDialog first if needed
    if ! installSwiftDialog; then
        log_error "Failed to install swiftDialog"
        exit 1
    fi

    # Show user dialog FIRST to get their choice
    if [[ "$notifyUser" == "yes" ]] && [[ -f "$notificationApp" ]]; then
        log_verbose "Displaying options dialog to user for volume: $volumeName ($VolumeID)"

        # Construct custom message including volume name
        customMessage=$(build_disk_message "$volumeName" "$VolumeID" "APFS" "$subTitlePassword")

        if [[ "$DRY_RUN" == "yes" ]]; then
            log_operation "swiftDialog" "password prompt"
            Password="DRY_RUN_PASSWORD"
            dialogExitCode=0
        else
            dialog=$(runDialogAsUser --title "$title" --message "$customMessage" --button1text "$mainButtonLabelPassword" --button2text "$secondaryButtonLabelPassword" --infobuttontext "$exitButtonLabel" --quitoninfo --icon "$iconPath" --textfield "$secondTitlePassword",prompt="$placeholderPassword",regex="$passwordRegex",regexerror="$passwordRegexErrorMessage",secure=true,required=yes --textfield "$secondTitlePasswordConfirm",prompt="$placeholderPasswordConfirm",secure=true,required=yes --width 820 --height 720 --json)
            dialogExitCode=$?
            Password=$(readPasswordFromDialog "$dialog")
        fi
    else
        log_error "User notification is disabled or swiftDialog is not available"
        exit 1
    fi

    case $dialogExitCode in
        0)
        log_info "User chose to encrypt disk $DiskID"

        # Check AC Power only when user chooses to encrypt
        if ! checkACPower; then
            exit 1
        fi

        if [[ -z "$Password" ]] && [[ "$DRY_RUN" != "yes" ]]; then
            log_error "Password is empty, cannot proceed"
            exit 1
        fi

        log_verbose "Password received (length: ${#Password} characters)"

        if [[ "$notifyUserHint" == "yes" ]] && [[ -f "$notificationApp" ]]; then
            log_verbose "Displaying hint prompt to user"

            if [[ "$DRY_RUN" == "yes" ]]; then
                log_operation "swiftDialog" "hint prompt"
                Passphrase="DRY_RUN_HINT"
            else
                hintDialog=$(runDialogAsUser --title "$title" --message "$subTitleHint" --button1text "$mainButtonLabelHint" --button2text "$secondaryButtonLabelHint" --icon "$iconPath" --textfield "$secondTitleHint",prompt="$placeholderHint",regex="$hintRegex",regexerror="$hintRegexErrorMessage" --json)
                Passphrase=$(dialog_text_value "$hintDialog" "$secondTitleHint")
                if hint_contains_password "$Passphrase" "$Password"; then
                    log_warn "Password hint not used: it contained the password"
                    show_notice "$hintContainsPasswordMessage"
                    Passphrase=""
                fi
            fi

            if [[ -n "$Passphrase" ]]; then
                log_verbose "Hint provided by user"
            else
                log_verbose "No hint provided by user"
            fi
        fi

        if [[ "$notifyUser" == "yes" ]] && [[ -f "$notificationApp" ]] && [[ -n "$Password" ]]; then

            # The disk is writable for a moment while it is encrypted; keep the
            # protection pass from making it read-only in the middle of that.
            mark_encrypting "$VolumeID"

            # Only this volume: unmountDisk would unmount its siblings too
            log_operation "diskutil unmount" "$VolumeID"
            [[ "$DRY_RUN" != "yes" ]] && diskutil unmount "$VolumeID" 2>/dev/null

            log_operation "diskutil mount" "$VolumeID"
            [[ "$DRY_RUN" != "yes" ]] && diskutil mount "$VolumeID"

            log_operation "diskutil apfs encryptVolume" "$VolumeID -user disk"

            if [[ "$DRY_RUN" == "yes" ]]; then
                log_info "DRY RUN: Encryption would start for $VolumeID"
                encryptSuccess=true
            else
                if printf '%s' "$Password" | diskutil apfs encryptVolume "$VolumeID" -user "disk" -stdinpassphrase; then
                    encryptSuccess=true
                else
                    encryptSuccess=false
                fi
            fi

            if [[ "$encryptSuccess" == true ]]; then
                log_info "Encryption started successfully for $VolumeID"

                if [[ -n "$Passphrase" ]]; then
                    log_verbose "Setting passphrase hint"
                    sleep 5

                    log_operation "diskutil unmount" "$VolumeID"
                    [[ "$DRY_RUN" != "yes" ]] && diskutil unmount "$VolumeID" 2>/dev/null

                    log_operation "diskutil apfs unlockVolume" "$VolumeID"

                    if [[ "$DRY_RUN" == "yes" ]] || printf '%s' "$Password" | diskutil apfs unlockVolume "$VolumeID" -stdinpassphrase; then
                        log_operation "diskutil apfs setPassphraseHint" "$VolumeID"

                        if [[ "$DRY_RUN" != "yes" ]]; then
                            diskutil apfs setPassphraseHint "$VolumeID" -user "disk" -hint "$Passphrase"
                        fi

                        log_info "Passphrase hint set successfully"
                    else
                        log_warn "Failed to unlock volume for hint setting"
                    fi
                fi

                clear_encrypting
                # One notice. encryptVolume returns as soon as encryption has
                # started; the rest happens in the background.
                [[ "$DRY_RUN" != "yes" ]] && show_notice "$(fill_name "$encryptionStartedMessage" "$volumeName")"

                # Track this encrypted volume for summary
                track_encrypted_volume "$volumeName" "$VolumeID" "APFS"

                log_info "APFS disk encryption workflow completed successfully"
                return 0
            else
                log_error "Encryption failed for $VolumeID"
                clear_encrypting
                if [[ "$DRY_RUN" != "yes" ]]; then
                    # It was mounted writable to be encrypted: protect it again
                    recover_after_failed_operation "$VolumeID" "$volumeName" \
                        "$encryptionFailedMessage" "$defaultEncryptionFailedMessage"
                fi
                return 1
            fi
        fi
        ;;
        2)
        log_info "$loggedInUser decided to keep $DiskID mounted as read-only"
        # Already read-only from discovery, unless that failed: then try again
        retry_read_only_if_failed "$VolumeID" "$volumeName"
        return 2
        ;;
        4|10|20|30|201)
        # Timer, quit key or dialog closed: same as Keep Read-Only
        log_info "Dialog closed for $DiskID without a choice; keeping it read-only"
        retry_read_only_if_failed "$VolumeID" "$volumeName"
        return 2
        ;;
        3)
        log_info "$loggedInUser decided to eject $DiskID"
        log_operation "diskutil unmountDisk" "$DiskID"
        [[ "$DRY_RUN" != "yes" ]] && diskutil unmountDisk "$DiskID" 2>/dev/null
        return 3
        ;;
    esac
}

processHFSDisk() {
    local DiskID=$1
    local VolumeID=$2
    local volumeName=$3

    log_info "Processing HFS disk: $DiskID (Volume: $VolumeID, Name: '$volumeName')"
    log_warn "HFS volume requires conversion to APFS before encryption"

    # Install swiftDialog first if needed
    if ! installSwiftDialog; then
        log_error "Failed to install swiftDialog"
        exit 1
    fi

    # Show user dialog FIRST to get their choice
    if [[ "$notifyUser" == "yes" ]] && [[ -f "$notificationApp" ]]; then
        log_verbose "Displaying conversion options to user for volume: $volumeName ($VolumeID)"

        # Construct custom message including volume name
        customMessage=$(build_disk_message "$volumeName" "$VolumeID" "Mac OS Extended (HFS+)" "$subTitleConversion")

        if [[ "$DRY_RUN" == "yes" ]]; then
            log_operation "swiftDialog" "conversion prompt"
            Password="DRY_RUN_PASSWORD"
            dialogExitCode=0
        else
            dialog=$(runDialogAsUser --title "$title" --message "$customMessage" --button1text "$mainButtonLabelConversion" --button2text "$secondaryButtonLabelPassword" --infobuttontext "$exitButtonLabel" --quitoninfo --icon "$iconPath" --textfield "$secondTitlePassword",prompt="$placeholderPassword",regex="$passwordRegex",regexerror="$passwordRegexErrorMessage",secure=true,required=yes --textfield "$secondTitlePasswordConfirm",prompt="$placeholderPasswordConfirm",secure=true,required=yes --width 820 --height 720 --json)
            dialogExitCode=$?
            Password=$(readPasswordFromDialog "$dialog")
        fi
    else
        log_error "User notification is disabled or swiftDialog is not available"
        exit 1
    fi

    case $dialogExitCode in
        0)
        log_info "User chose to convert and encrypt disk $DiskID"

        # Check AC Power only when user chooses to encrypt
        if ! checkACPower; then
            exit 1
        fi

        if [[ -z "$Password" ]] && [[ "$DRY_RUN" != "yes" ]]; then
            log_error "Password is empty, cannot proceed"
            exit 1
        fi

        if [[ "$notifyUserHint" == "yes" ]] && [[ -f "$notificationApp" ]]; then
            if [[ "$DRY_RUN" == "yes" ]]; then
                Passphrase="DRY_RUN_HINT"
            else
                hintDialog=$(runDialogAsUser --title "$title" --message "$subTitleHint" --button1text "$mainButtonLabelHint" --button2text "$secondaryButtonLabelHint" --icon "$iconPath" --textfield "$secondTitleHint",prompt="$placeholderHint",regex="$hintRegex",regexerror="$hintRegexErrorMessage" --json)
                Passphrase=$(dialog_text_value "$hintDialog" "$secondTitleHint")
                if hint_contains_password "$Passphrase" "$Password"; then
                    log_warn "Password hint not used: it contained the password"
                    show_notice "$hintContainsPasswordMessage"
                    Passphrase=""
                fi
            fi
        fi

        if [[ "$notifyUser" == "yes" ]] && [[ -f "$notificationApp" ]] && [[ -n "$Password" ]]; then

            mark_encrypting "$VolumeID"
            # Conversion can take minutes: show a window with a moving bar
            [[ "$DRY_RUN" != "yes" ]] && start_working_notice "$(fill_name "$conversionWorkingMessage" "$volumeName")"

            # Only this volume: unmountDisk would unmount its siblings too
            log_operation "diskutil unmount" "$VolumeID"
            [[ "$DRY_RUN" != "yes" ]] && diskutil unmount "$VolumeID" 2>/dev/null

            log_operation "diskutil mount" "$VolumeID"
            [[ "$DRY_RUN" != "yes" ]] && diskutil mount "$VolumeID"

            log_operation "diskutil apfs convert" "$VolumeID"

            if [[ "$DRY_RUN" == "yes" ]]; then
                log_info "DRY RUN: Conversion to APFS would proceed"
                convertSuccess=true
                NewDiskID="disk99"
                NewVolumeID="disk99s1"
            else
                if diskutil apfs convert "$VolumeID"; then
                    convertSuccess=true
                    log_info "Conversion to APFS successful"

                    sleep 2
                    NewDiskID=$(diskutil list "$DiskID" | grep -o 'Container disk[0-9]*' | awk '{print $2}')
                    NewVolumeID="${NewDiskID}s1"

                    log_info "New APFS container: $NewDiskID, Volume: $NewVolumeID"
                    mark_encrypting "$NewVolumeID"
                else
                    convertSuccess=false
                fi
            fi

            stop_working_notice

            if [[ "$convertSuccess" == true ]]; then
                log_operation "diskutil apfs encryptVolume" "$NewVolumeID -user disk"

                if [[ "$DRY_RUN" == "yes" ]] || printf '%s' "$Password" | diskutil apfs encryptVolume "$NewVolumeID" -user "disk" -stdinpassphrase; then
                    log_info "Encryption started successfully for $NewVolumeID"

                    if [[ -n "$Passphrase" ]]; then
                        sleep 5
                        log_operation "diskutil unmount" "$NewVolumeID"
                        [[ "$DRY_RUN" != "yes" ]] && diskutil unmount "$NewVolumeID" 2>/dev/null

                        if [[ "$DRY_RUN" == "yes" ]] || printf '%s' "$Password" | diskutil apfs unlockVolume "$NewVolumeID" -stdinpassphrase; then
                            log_operation "diskutil apfs setPassphraseHint" "$NewVolumeID"
                            [[ "$DRY_RUN" != "yes" ]] && diskutil apfs setPassphraseHint "$NewVolumeID" -user "disk" -hint "$Passphrase"
                            log_info "Passphrase hint set successfully"
                        fi
                    fi

                    clear_encrypting
                    [[ "$DRY_RUN" != "yes" ]] && show_notice "$(fill_name "$encryptionStartedMessage" "$volumeName")"

                    # Track this encrypted volume for summary
                    track_encrypted_volume "$volumeName" "$NewVolumeID" "HFS+ (Converted)"

                    log_info "HFS conversion and encryption workflow completed successfully"
                    return 0
                else
                    log_error "Encryption failed for $NewVolumeID"
                    clear_encrypting
                    if [[ "$DRY_RUN" != "yes" ]]; then
                        recover_after_failed_operation "$NewVolumeID" "$volumeName" \
                            "$encryptionFailedMessage" "$defaultEncryptionFailedMessage"
                    fi
                    return 1
                fi
            else
                log_error "APFS conversion failed"
                clear_encrypting
                if [[ "$DRY_RUN" != "yes" ]]; then
                    volume_after_failed_conversion "$DiskID" "$VolumeID"
                    recover_after_failed_operation "$PROTECT_VOLUME_ID" "$volumeName" \
                        "$conversionFailedMessage" "$defaultConversionFailedMessage"
                fi
                return 1
            fi
        fi
        ;;
        2)
        log_info "$loggedInUser decided to keep $DiskID mounted as read-only"
        # Already read-only from discovery, unless that failed: then try again
        retry_read_only_if_failed "$VolumeID" "$volumeName"
        return 2
        ;;
        4|10|20|30|201)
        # Timer, quit key or dialog closed: same as Keep Read-Only
        log_info "Dialog closed for $DiskID without a choice; keeping it read-only"
        retry_read_only_if_failed "$VolumeID" "$volumeName"
        return 2
        ;;
        3)
        log_info "$loggedInUser decided to eject $DiskID"
        log_operation "diskutil unmountDisk" "$DiskID"
        [[ "$DRY_RUN" != "yes" ]] && diskutil unmountDisk "$DiskID" 2>/dev/null
        return 3
        ;;
    esac
}

processNonEncryptableDisk() {
    local DiskID=$1
    local VolumeID=$2
    local volumeName=$3

    log_info "Processing non-encryptable disk: $DiskID (Volume: $VolumeID, Name: '$volumeName')"
    log_info "Volume type (ExFAT/FAT/NTFS) requires erasure to encrypt - not offering encryption option"

    # Install swiftDialog first if needed
    if ! installSwiftDialog; then
        log_error "Failed to install swiftDialog"
        exit 1
    fi

    # Show informational dialog with only Keep Read-Only and Eject options
    if [[ "$notifyUser" == "yes" ]] && [[ -f "$notificationApp" ]]; then
        log_verbose "Displaying read-only/eject options to user for volume: $volumeName ($VolumeID)"

        # Get the file system type for display
        fsType=$(diskutil info "$VolumeID" 2>/dev/null | grep "Type (Bundle):" | sed 's/.*Type (Bundle):[[:space:]]*//')
        case "$fsType" in
            exfat) fsDisplay="ExFAT" ;;
            msdos) fsDisplay="FAT" ;;
            ntfs)  fsDisplay="NTFS" ;;
            "")    fsDisplay="Unknown format" ;;
            *)     fsDisplay="$fsType" ;;
        esac

        customMessage=$(build_disk_message "$volumeName" "$VolumeID" "$fsDisplay" "$subTitleNonEncryptable")

        # The sidebar does not scroll, so this text and the dialog size below
        # must fit together. Check it on screen after any change.
        infoboxMessage="### Camera cards\n\n⚠️ **Do not erase or encrypt camera cards.** Keep them read-only.\n\n### External drives\n\nTo encrypt an external drive only:\n\n**1.** Back up all data.  \n**2.** Erase in Disk Utility as **APFS (Encrypted)**.\n\nErasing deletes everything on the disk."

        if [[ "$DRY_RUN" == "yes" ]]; then
            log_operation "swiftDialog" "informational prompt (read-only/eject only)"
            dialogExitCode=0
        else
            runDialogAsUser \
                --title "$title" \
                --message "$customMessage" \
                --button1text "$secondaryButtonLabelNonEncryptable" \
                --button2text "$exitButtonLabelNonEncryptable" \
                --icon "$iconPathNonEncryptable" \
                --infobox "$infoboxMessage" \
                --width 700 \
                --height 660
            dialogExitCode=$?
        fi
    else
        log_error "User notification is disabled or swiftDialog is not available"
        exit 1
    fi

    # Keep Read-Only is button 1, the default (blue, and what Return chooses):
    # read-only is what people need to use a camera card. Eject is button 2.
    case $dialogExitCode in
        2)
        # Button 2: Eject
        log_info "$loggedInUser chose to eject $DiskID ($volumeName)"
        log_operation "diskutil unmountDisk" "$DiskID"
        [[ "$DRY_RUN" != "yes" ]] && diskutil unmountDisk "$DiskID" 2>/dev/null

        # Mark as processed to prevent re-triggering
        mark_as_processed "$VolumeID"

        return 3
        ;;
        0)
        # Button 1: Keep Read-Only
        log_info "$loggedInUser chose to keep $DiskID ($volumeName) mounted as read-only"
        # Already read-only from discovery, unless that failed: then try again
        retry_read_only_if_failed "$VolumeID" "$volumeName"

        # Mark as processed to prevent re-triggering
        mark_as_processed "$VolumeID"

        return 2
        ;;
        *)
        # Any other exit code (e.g., dialog closed)
        log_info "Dialog closed by user for $DiskID ($volumeName), keeping read-only"
        retry_read_only_if_failed "$VolumeID" "$volumeName"

        # Mark as processed to prevent re-triggering
        mark_as_processed "$VolumeID"

        return 2
        ;;
    esac
}

###########################################
########## LOG ROTATION FUNCTION ###########
###########################################

rotate_logs() {
    local log_file="/var/log/diskencrypter.log"
    local error_log_file="/var/log/diskencrypter_error.log"
    local archive_dir="/var/log/diskencrypter_archives"
    local today=$(date +"%Y-%m-%d")

    # Create archive directory if it doesn't exist
    if [[ ! -d "$archive_dir" ]]; then
        mkdir -p "$archive_dir" 2>/dev/null
        chmod 755 "$archive_dir" 2>/dev/null
    fi

    # Check if logs need rotation (if they have entries from previous days)
    if [[ -f "$log_file" ]]; then
        # Get the date of the first log entry (if it exists)
        local first_log_date=$(head -1 "$log_file" 2>/dev/null | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}' | head -1)

        # If log exists and has a date, and it's not today, rotate it
        if [[ -n "$first_log_date" ]] && [[ "$first_log_date" != "$today" ]]; then
            local archive_name="diskencrypter_${first_log_date}.log"

            # Archive the old log with compression
            if [[ -s "$log_file" ]]; then
                gzip -c "$log_file" > "$archive_dir/$archive_name.gz" 2>/dev/null
                : > "$log_file"  # Truncate the log file
                echo "[$(date +"%Y-%m-%d %H:%M:%S")] INFO: Log rotated, archived to $archive_dir/$archive_name.gz" >> "$log_file"
            fi
        fi
    fi

    # Rotate error log
    if [[ -f "$error_log_file" ]]; then
        local first_error_date=$(head -1 "$error_log_file" 2>/dev/null | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}' | head -1)

        if [[ -n "$first_error_date" ]] && [[ "$first_error_date" != "$today" ]]; then
            local error_archive_name="diskencrypter_error_${first_error_date}.log"

            if [[ -s "$error_log_file" ]]; then
                gzip -c "$error_log_file" > "$archive_dir/$error_archive_name.gz" 2>/dev/null
                : > "$error_log_file"
                echo "[$(date +"%Y-%m-%d %H:%M:%S")] INFO: Error log rotated, archived to $archive_dir/$error_archive_name.gz" >> "$error_log_file"
            fi
        fi
    fi

    # Clean up archives older than 30 days
    if [[ -d "$archive_dir" ]]; then
        find "$archive_dir" -name "*.log.gz" -type f -mtime +30 -delete 2>/dev/null
    fi
}

###########################################
############ MAIN EXECUTION ###############
###########################################

# Starts the dialog worker in the background unless one is already running.
# It outlives this pass: the launchd job sets AbandonProcessGroup.
start_dialog_worker() {
    local owner
    owner=$(cat "$DIALOG_LOCK_FILE/pid" 2>/dev/null)
    if [[ "$owner" =~ ^[0-9]+$ ]] && kill -0 "$owner" 2>/dev/null; then
        log_info "Dialog worker already running (PID $owner); it will show the new dialog next"
        return 0
    fi
    log_info "Starting dialog worker"
    # A plain background process, not nohup: under a system LaunchDaemon there
    # is no console session, and nohup exits with "can't detach from console"
    # without running anything. AbandonProcessGroup keeps this one alive.
    /bin/bash "$SCRIPT_PATH" --dialogs ${DRY_RUN_CLI:+--dry-run} \
        ${LOG_LEVEL_CLI:+--log-level "$LOG_LEVEL_CLI"} </dev/null &
    disown 2>/dev/null
}

# Shows one queued dialog after checking the disk is still the same, still
# unencrypted and not under a Disk Encrypter Access exception.
handle_pending_entry() {
    local entry=$1 volType diskID volumeID uuid failed volName current info
    IFS='|' read -r volType diskID volumeID uuid failed volName <<< "$entry"

    info=$(diskutil info -plist "${uuid:-$volumeID}" 2>/dev/null)
    current=$(printf '%s' "$info" | /usr/bin/plutil -extract DeviceIdentifier raw -o - - 2>/dev/null)
    if [[ "$current" != "$volumeID" ]]; then
        log_info "Skipping queued dialog for \"$volName\" ($volumeID): the disk is gone or changed"
        return 0
    fi
    if [[ "$(printf '%s' "$info" | /usr/bin/plutil -extract FileVault raw -o - - 2>/dev/null)" == "true" ]]; then
        log_info "Skipping queued dialog for \"$volName\" ($volumeID): already encrypted"
        return 0
    fi
    if is_volume_write_exception_active "$volumeID"; then
        return 0
    fi

    READONLY_FAILED=" "
    [[ "$failed" == "yes" ]] && READONLY_FAILED=" $volumeID "

    log_info "========================================="
    log_info "Dialog for \"$volName\" ($volumeID) [$volType]"
    log_info "========================================="
    # Shown in the dialog, so the user knows another disk is queued
    DISKS_WAITING=$(pending_count)
    clear_encrypting
    # A subshell, so an error that ends one disk's handling ends only that one
    (
        case "$volType" in
            APFS) processAPFSDisk "$diskID" "$volumeID" "$volName" ;;
            HFS) processHFSDisk "$diskID" "$volumeID" "$volName" ;;
            NonEncryptable) processNonEncryptableDisk "$diskID" "$volumeID" "$volName" ;;
        esac
    )
    clear_encrypting
    stop_working_notice
}

run_dialog_worker() {
    acquire_lock_dir "$DIALOG_LOCK_FILE" 0 || exit 0

    log_info "========================================="
    log_info "DiskEncrypter dialog worker starting"
    log_info "========================================="

    loggedInUser=$( scutil <<< "show State:/Users/ConsoleUser" | awk '/Name :/ && ! /loginwindow/ { print $3 }' )
    if [[ -z "$loggedInUser" ]]; then
        log_info "No console user: queued dialogs wait until someone logs in"
        exit 0
    fi
    loggedInUserUID=$(id -u "$loggedInUser")
    readSettingsFile

    WORKER_SUMMARY_FILE=$(/usr/bin/mktemp "$STATE_DIR/.summary.XXXXXX") || WORKER_SUMMARY_FILE=""

    local entry line
    while true; do
        while entry=$(pending_pop); do
            handle_pending_entry "$entry"
        done
        # A pass may have queued a disk just as the queue ran dry
        release_lock
        [[ "$(pending_count)" -gt 0 ]] && acquire_lock_dir "$DIALOG_LOCK_FILE" 0 && continue
        break
    done

    if [[ -n "$WORKER_SUMMARY_FILE" ]]; then
        while IFS= read -r line; do
            [[ -n "$line" ]] && ENCRYPTED_VOLUMES+=("$line")
        done < "$WORKER_SUMMARY_FILE"
        /bin/rm -f "$WORKER_SUMMARY_FILE"
    fi
    # Each disk already had its own notice; a summary only helps for several
    [[ ${#ENCRYPTED_VOLUMES[@]} -gt 1 ]] && show_encryption_summary
    log_info "Dialog worker finished"
}

main() {
    if [[ "$DIALOG_MODE" == "yes" ]]; then
        run_dialog_worker
        exit 0
    fi

    # Try to acquire lock - exit silently if another instance is running
    if ! acquire_lock; then
        log_info "Another protection pass is running, exiting"
        exit 0
    fi
    local volumesAtStart
    volumesAtStart=$(ls -1 /Volumes 2>/dev/null)

    # Rotate logs at the start of each run
    rotate_logs
    # Determine configuration source
    local dryRunSource="default"
    local logLevelSource="default"

    [[ -n "$DRY_RUN_CLI" ]] && dryRunSource="command-line"
    [[ -z "$DRY_RUN_CLI" ]] && [[ -n "$DRY_RUN_RAW" ]] && dryRunSource="plist"

    [[ -n "$LOG_LEVEL_CLI" ]] && logLevelSource="command-line"
    [[ -z "$LOG_LEVEL_CLI" ]] && [[ -n "$LOG_LEVEL_RAW" ]] && logLevelSource="plist"

    log_info "========================================="
    log_info "DiskEncrypter Script Starting"
    log_info "Version: 2.4.14 (Hardened enforcement)"
    log_info "========================================="
    log_info "DRY RUN MODE: $DRY_RUN (source: $dryRunSource)"
    log_info "LOG LEVEL: $LOG_LEVEL (source: $logLevelSource)"
    log_info "  0=minimal, 1=normal, 2=verbose, 3=debug"
    log_info "========================================="

    if [[ "$DRY_RUN" == "yes" ]]; then
        log_warn "*** DRY RUN MODE ENABLED - NO ACTUAL OPERATIONS WILL BE PERFORMED ***"
    fi

    loggedInUser=$( scutil <<< "show State:/Users/ConsoleUser" | awk '/Name :/ && ! /loginwindow/ { print $3 }' )
    log_info "Logged in user: $loggedInUser"

    # Get user ID for GUI session context
    if [[ -n "$loggedInUser" ]]; then
        loggedInUserUID=$(id -u "$loggedInUser")
        log_debug "Logged in user UID: $loggedInUserUID"
    else
        # Protection must not depend on someone being logged in (login window,
        # boot, after logout). Discovery still runs and makes volumes read-only;
        # only the dialogs are skipped.
        log_warn "No logged in user found; enforcing read-only without dialogs"
        NO_CONSOLE_USER="yes"
    fi

    remove_legacy_tracking_files
    checkFullDiskAccess
    readSettingsFile

    log_verbose "Scanning for removable disks (external and internal SD cards)"

    # Get external physical drives
    ExternalDisks=$(diskutil list external physical | grep "/dev/disk" | awk '{print $1}')

    # Get internal physical drives (for SD card slots)
    InternalDisks=$(diskutil list internal physical | grep "/dev/disk" | awk '{print $1}')

    # Filter internal disks to only include removable media (SD cards, etc.)
    # Exclude the main system disk by checking if it's the boot disk
    RemovableInternalDisks=""
    if [[ -n "$InternalDisks" ]]; then
        while IFS= read -r disk; do
            [[ -z "$disk" ]] && continue

            # Check if this is removable media (not the system disk)
            diskInfo=$(diskutil info "$disk" 2>/dev/null)
            isRemovable=$(echo "$diskInfo" | grep "Removable Media:" | awk '{print $3}')
            isInternal=$(echo "$diskInfo" | grep "Device Location:" | grep "Internal")

            # Include if it's marked as removable OR if it's an SD card reader
            if [[ "$isRemovable" == "Removable" ]] || echo "$diskInfo" | grep -q "SD Card"; then
                log_debug "Found removable internal disk: $disk"
                if [[ -z "$RemovableInternalDisks" ]]; then
                    RemovableInternalDisks="$disk"
                else
                    RemovableInternalDisks="$RemovableInternalDisks"$'\n'"$disk"
                fi
            fi
        done <<< "$InternalDisks"
    fi

    # Combine external and removable internal disks
    if [[ -n "$ExternalDisks" ]] && [[ -n "$RemovableInternalDisks" ]]; then
        AllRemovableDisks="$ExternalDisks"$'\n'"$RemovableInternalDisks"
    elif [[ -n "$ExternalDisks" ]]; then
        AllRemovableDisks="$ExternalDisks"
    elif [[ -n "$RemovableInternalDisks" ]]; then
        AllRemovableDisks="$RemovableInternalDisks"
    else
        AllRemovableDisks=""
    fi

    if [[ -z $AllRemovableDisks ]]; then
        log_info "No removable disks mounted"
        exit 0
    fi

    diskCount=$(echo "$AllRemovableDisks" | wc -l | tr -d ' ')
    log_info "Found $diskCount removable disk(s)"

    # Array to store unencrypted volumes for processing
    declare -a UNENCRYPTED_QUEUE=()

    log_info "========================================="
    log_info "Phase 1: Scanning for unencrypted volumes"
    log_info "========================================="

    # PHASE 1: Discovery - scan all drives and build queue
    while IFS= read -r DiskID; do
        [[ -z "$DiskID" ]] && continue

        log_verbose "Scanning disk: $DiskID"

        StorageInfo=$(diskutil list "$DiskID")
        log_debug "Storage info for $DiskID:\n$StorageInfo"

        # Track if we found any partitions on this disk
        foundPartitions=false

        # Check for APFS containers (can coexist with other partition types)
        if [[ $StorageInfo =~ "Apple_APFS" ]]; then
            log_verbose "Detected APFS partition(s) on $DiskID"

            ContainerDiskID=$(echo "$StorageInfo" | grep -o 'Container disk[0-9]*' | awk '{print $2}')

            if [[ -n "$ContainerDiskID" ]]; then
                log_verbose "Container Disk ID: $ContainerDiskID"

                # Get full APFS container info
                apfsInfo=$(diskutil apfs list "$ContainerDiskID" 2>&1)

                # Extract all volumes in this container
                volumeList=$(echo "$apfsInfo" | grep -E "^\s+\+-> Volume" | awk '{print $3}')

                if [[ -n "$volumeList" ]]; then
                    log_verbose "Found volumes in $ContainerDiskID: $(echo $volumeList | tr '\n' ' ')"

                    # Process each volume in the container
                    volumeProcessed=false
                    while IFS= read -r VolumeID; do
                        [[ -z "$VolumeID" ]] && continue

                        log_verbose "Checking volume: $VolumeID"

                        # Get detailed info for this specific volume
                        # Use grep with context to get 10 lines after the volume marker
                        volumeInfo=$(echo "$apfsInfo" | grep -A 10 "+-> Volume $VolumeID ")

                        # Check FileVault status for this volume
                        volumeFileVaultLine=$(echo "$volumeInfo" | grep "FileVault:" | sed 's/.*FileVault:[[:space:]]*//')
                        volumeName=$(echo "$volumeInfo" | grep "Name:" | sed 's/.*Name:[[:space:]]*//' | sed 's/ (Case.*$//')

                        log_verbose "Volume $VolumeID ($volumeName): FileVault=$volumeFileVaultLine"

                        # Check if this volume is locked
                        if echo "$volumeFileVaultLine" | grep -q "Locked"; then
                            log_verbose "Volume $VolumeID ($volumeName) is encrypted and locked, skipping"
                            continue
                        fi

                        # Check if this volume is already encrypted (Yes or Yes (Unlocked))
                        if echo "$volumeFileVaultLine" | grep -q "^Yes"; then
                            log_verbose "Volume $VolumeID ($volumeName) is already encrypted, skipping"
                            continue
                        fi

                        # Check if volume is mounted read-only
                        volumeMountInfo=$(diskutil info "$VolumeID" 2>/dev/null | grep "Volume Read-Only:" | sed 's/.*Volume Read-Only:[[:space:]]*//')
                        if [[ "$volumeMountInfo" =~ ^Yes ]]; then
                            log_verbose "Volume $VolumeID ($volumeName) is mounted read-only, skipping"
                            continue
                        fi

                        # Check if volume is not mounted at all
                        volumeMounted=$(diskutil info "$VolumeID" 2>/dev/null | grep "Mounted:" | sed 's/.*Mounted:[[:space:]]*//')
                        if [[ "$volumeMounted" == "No" ]]; then
                            log_verbose "Volume $VolumeID ($volumeName) is not mounted, skipping"
                            continue
                        fi

                        # Found an unencrypted volume (FileVault: No)
                        if [[ "$volumeFileVaultLine" == "No" ]]; then
                            log_info "Found unencrypted APFS volume: $VolumeID ($volumeName)"

                            if is_being_encrypted "$VolumeID"; then
                                log_info "Volume $VolumeID ($volumeName) is being encrypted right now; leaving it alone"
                                continue
                            fi

                            if is_volume_write_exception_active "$VolumeID"; then
                                continue
                            fi

                            # Protect first. A failure is recorded by mountReadOnly and the volume is
                            # still queued so the user can eject or encrypt it.
                            mountReadOnly "$VolumeID" "$volumeName"
                            roResult=$?
                            if [[ $roResult -eq 2 ]]; then
                                continue   # taken offline: protected, nothing to ask
                            fi
                            if [[ $roResult -ne 0 ]]; then
                                READONLY_FAILED+="$VolumeID "
                            fi

                            # The cooldown only suppresses a repeat dialog; it never skips protection,
                            # and a disk that could not be made read-only always gets its dialog.
                            if ! readonly_failed "$VolumeID" && is_recently_processed "$VolumeID"; then
                                continue
                            fi

                            UNENCRYPTED_QUEUE+=("APFS|$ContainerDiskID|$VolumeID|$volumeName")
                            volumeProcessed=true
                            foundPartitions=true
                        fi

                    done <<< "$volumeList"

                    if [[ "$volumeProcessed" == false ]]; then
                        log_verbose "All volumes in $ContainerDiskID are already encrypted"
                    fi
                else
                    log_warn "No volumes found in container $ContainerDiskID"
                fi
            else
                log_warn "Could not determine APFS container for $DiskID"
            fi
        fi

        # Check for HFS+ partitions (can coexist with APFS)
        if [[ $StorageInfo =~ "Apple_HFS" ]]; then
            log_verbose "Detected HFS+ partition(s) on $DiskID"

            # Get all HFS+ partitions on this disk
            hfsPartitions=$(echo "$StorageInfo" | grep "Apple_HFS" | awk '{print $NF}')

            while IFS= read -r VolumeID; do
                [[ -z "$VolumeID" ]] && continue

                log_verbose "Checking HFS+ volume: $VolumeID"

                volumeName=$(diskutil info "$VolumeID" 2>/dev/null | grep "Volume Name:" | sed 's/.*Volume Name:[[:space:]]*//')
                if [[ -z "$volumeName" ]]; then
                    volumeName="ExternalDisk"
                fi
                log_verbose "Volume Name: '$volumeName'"

                # Check if volume is mounted read-only
                volumeMountInfo=$(diskutil info "$VolumeID" 2>/dev/null | grep "Volume Read-Only:" | sed 's/.*Volume Read-Only:[[:space:]]*//')
                if [[ "$volumeMountInfo" =~ ^Yes ]]; then
                    log_verbose "Volume $VolumeID ($volumeName) is mounted read-only, skipping"
                    continue
                fi

                # Check if volume is not mounted at all
                volumeMounted=$(diskutil info "$VolumeID" 2>/dev/null | grep "Mounted:" | sed 's/.*Mounted:[[:space:]]*//')
                if [[ "$volumeMounted" == "No" ]]; then
                    log_verbose "Volume $VolumeID ($volumeName) is not mounted, skipping"
                    continue
                fi

                log_info "Found unencrypted HFS+ volume: $VolumeID ($volumeName)"

                if is_being_encrypted "$VolumeID"; then
                    log_info "Volume $VolumeID ($volumeName) is being encrypted right now; leaving it alone"
                    continue
                fi

                if is_volume_write_exception_active "$VolumeID"; then
                    continue
                fi

                # Protect first. A failure is recorded by mountReadOnly and the volume is
                # still queued so the user can eject or encrypt it.
                mountReadOnly "$VolumeID" "$volumeName"
                roResult=$?
                if [[ $roResult -eq 2 ]]; then
                    continue   # taken offline: protected, nothing to ask
                fi
                if [[ $roResult -ne 0 ]]; then
                    READONLY_FAILED+="$VolumeID "
                fi

                # The cooldown only suppresses a repeat dialog; it never skips protection,
                # and a disk that could not be made read-only always gets its dialog.
                if ! readonly_failed "$VolumeID" && is_recently_processed "$VolumeID"; then
                    continue
                fi

                UNENCRYPTED_QUEUE+=("HFS|$DiskID|$VolumeID|$volumeName")
                foundPartitions=true

            done <<< "$hfsPartitions"
        fi

        # Check for ExFAT/FAT/NTFS partitions - now marked as non-encryptable
        if [[ $StorageInfo =~ "Microsoft Basic Data" ]] || [[ $StorageInfo =~ "Windows_FAT" ]] || [[ $StorageInfo =~ "DOS_FAT" ]] || [[ $StorageInfo =~ "Windows_NTFS" ]]; then
            log_verbose "Detected ExFAT/FAT/NTFS partition(s) on $DiskID"

            # Get all ExFAT/FAT/NTFS partitions on this disk
            fatPartitions=$(echo "$StorageInfo" | grep -E "(Microsoft Basic Data|Windows_FAT|DOS_FAT|Windows_NTFS)" | awk '{print $NF}')

            while IFS= read -r VolumeID; do
                [[ -z "$VolumeID" ]] && continue

                log_verbose "Checking ExFAT/FAT/NTFS volume: $VolumeID"

                volumeName=$(diskutil info "$VolumeID" 2>/dev/null | grep "Volume Name:" | sed 's/.*Volume Name:[[:space:]]*//')
                if [[ -z "$volumeName" ]]; then
                    volumeName="ExternalDisk"
                fi
                log_verbose "Volume Name: '$volumeName'"

                # Check if volume is mounted read-only
                volumeMountInfo=$(diskutil info "$VolumeID" 2>/dev/null | grep "Volume Read-Only:" | sed 's/.*Volume Read-Only:[[:space:]]*//')
                if [[ "$volumeMountInfo" =~ ^Yes ]]; then
                    log_verbose "Volume $VolumeID ($volumeName) is mounted read-only, skipping"
                    continue
                fi

                # Check if volume is not mounted at all
                volumeMounted=$(diskutil info "$VolumeID" 2>/dev/null | grep "Mounted:" | sed 's/.*Mounted:[[:space:]]*//')
                if [[ "$volumeMounted" == "No" ]]; then
                    log_verbose "Volume $VolumeID ($volumeName) is not mounted, skipping"
                    continue
                fi

                log_info "Found non-encryptable volume: $VolumeID ($volumeName)"

                if is_being_encrypted "$VolumeID"; then
                    log_info "Volume $VolumeID ($volumeName) is being encrypted right now; leaving it alone"
                    continue
                fi

                if is_volume_write_exception_active "$VolumeID"; then
                    continue
                fi

                # Protect first. A failure is recorded by mountReadOnly and the volume is
                # still queued so the user can eject or encrypt it.
                mountReadOnly "$VolumeID" "$volumeName"
                roResult=$?
                if [[ $roResult -eq 2 ]]; then
                    continue   # taken offline: protected, nothing to ask
                fi
                if [[ $roResult -ne 0 ]]; then
                    READONLY_FAILED+="$VolumeID "
                fi

                # The cooldown only suppresses a repeat dialog; it never skips protection,
                # and a disk that could not be made read-only always gets its dialog.
                if ! readonly_failed "$VolumeID" && is_recently_processed "$VolumeID"; then
                    continue
                fi

                # Mark as NonEncryptable instead of ExFAT
                UNENCRYPTED_QUEUE+=("NonEncryptable|$DiskID|$VolumeID|$volumeName")
                foundPartitions=true

            done <<< "$fatPartitions"
        fi

        if [[ "$foundPartitions" == false ]]; then
            log_verbose "No unencrypted partitions that need a decision on $DiskID"
            log_debug "Storage info: $StorageInfo"
        fi

    done <<< "$AllRemovableDisks"

    # Report discovery results
    log_info "========================================="
    log_info "Discovery complete: Found ${#UNENCRYPTED_QUEUE[@]} unencrypted volume(s)"
    log_info "========================================="

    # Exit if no unencrypted volumes found
    # Tell the user about disks taken offline because they could not be
    # protected. Shown without waiting, so other disks are not held up.
    if [[ ${#DISCONNECTED_VOLUMES[@]} -gt 0 ]] && [[ "$NO_CONSOLE_USER" != "yes" ]] \
        && [[ "$DRY_RUN" != "yes" ]] && [[ "$notifyUser" == "yes" ]] && [[ -f "$notificationApp" ]]; then
        local disconnectedList="" name
        for name in "${DISCONNECTED_VOLUMES[@]}"; do
            disconnectedList+="**\"$name\"**  "
        done
        show_notice "$disconnectedMessage\n\n$disconnectedList" &
    fi

    # Queue a dialog for each protected volume. The dialog worker shows them
    # one at a time in its own process, so this pass never waits for a user.
    local entry volType diskID volumeID volName failed
    if [[ "$notifyUser" == "yes" ]]; then
        for entry in "${UNENCRYPTED_QUEUE[@]}"; do
            IFS='|' read -r volType diskID volumeID volName <<< "$entry"
            failed="no"
            readonly_failed "$volumeID" && failed="yes"
            pending_add "$volType" "$diskID" "$volumeID" "$failed" "$volName" \
                && log_info "Queued a dialog for \"$volName\" ($volumeID) [$volType]"
        done
    elif [[ ${#UNENCRYPTED_QUEUE[@]} -gt 0 ]]; then
        log_info "notifyUser is off: ${#UNENCRYPTED_QUEUE[@]} volume(s) left read-only without a dialog"
    fi

    if [[ "$(pending_count)" -gt 0 ]]; then
        if [[ "$NO_CONSOLE_USER" == "yes" ]]; then
            log_info "No console user: queued dialogs wait until someone logs in"
        else
            start_dialog_worker
        fi
    fi

    # Anything mounted while this pass ran gets a pass of its own.
    # Only additions count: this pass's own unmounts and remounts would
    # otherwise trigger a pointless second pass.
    local newVolumes
    newVolumes=$(/usr/bin/comm -13 <(printf '%s\n' "$volumesAtStart" | sort) <(ls -1 /Volumes 2>/dev/null | sort))
    if [[ -n "$newVolumes" ]] && [[ "${DE_RESCAN:-0}" -lt 3 ]]; then
        log_info "A volume appeared during this pass; scanning again"
        release_lock
        export DE_RESCAN=$(( ${DE_RESCAN:-0} + 1 ))
        exec /bin/bash "$SCRIPT_PATH" ${DRY_RUN_CLI:+--dry-run} ${LOG_LEVEL_CLI:+--log-level "$LOG_LEVEL_CLI"}
    fi

    log_info "Protection pass complete"
}

main
