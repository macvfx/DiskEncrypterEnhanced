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

## Managed Preferences
settingsPlist="/Library/Managed Preferences/com.custom.diskencrypter.plist"

## Lock file to prevent concurrent runs
LOCK_FILE="/var/run/diskencrypter.lock"

## Processed volumes tracking (avoids showing the same dialog twice within the cooldown)
STATE_DIR="/var/db/DiskEncrypter"
PROCESSED_VOLUMES_FILE="$STATE_DIR/processed-volumes.txt"
LEGACY_PROCESSED_FILES=("/var/tmp/diskencrypter_processed.txt" "/var/tmp/diskencrypter_processed.txt.tmp")
COOLDOWN_SECONDS=30  # Don't prompt again for a volume within 30 seconds

## Set when no console user is logged in: enforce read-only, skip dialogs
NO_CONSOLE_USER="no"

## Space-separated BSD identifiers whose read-only step failed in this run
READONLY_FAILED=" "

## Enforcement failures are recorded here for inventory and support
ENFORCEMENT_STATUS_FILE="$STATE_DIR/last-enforcement-failure.txt"

###########################################
########## LOCK FILE FUNCTIONS ############
###########################################

acquire_lock() {
    # Try to acquire lock - simpler approach using mkdir atomic operation
    local max_wait=3
    local waited=0

    # Try to create lock directory atomically
    while ! mkdir "$LOCK_FILE" 2>/dev/null; do
        if [[ $waited -ge $max_wait ]]; then
            # Check if lock is stale (older than 2 minutes)
            if [[ -d "$LOCK_FILE" ]]; then
                local lock_age=$(($(date +%s) - $(stat -f %m "$LOCK_FILE" 2>/dev/null || echo 0)))
                if [[ $lock_age -gt 120 ]]; then
                    # Stale lock, remove it
                    rm -rf "$LOCK_FILE" 2>/dev/null
                    continue
                fi
            fi
            return 1
        fi
        sleep 1
        waited=$((waited + 1))
    done

    # Write PID to lock file
    echo $$ > "$LOCK_FILE/pid"
    return 0
}

release_lock() {
    rm -rf "$LOCK_FILE" 2>/dev/null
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
########## COMMAND LINE ARGUMENTS #########
###########################################

show_usage() {
    cat << EOF
Usage: $(basename "$0") [OPTIONS]

Monitors and enforces encryption on external drives.

OPTIONS:
    -d, --dry-run           Enable dry-run mode (no actual disk operations)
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

while [[ $# -gt 0 ]]; do
    case $1 in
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
    DRY_RUN_RAW=$( /usr/libexec/PlistBuddy -c "Print :dryRun" "$settingsPlist" 2>/dev/null )
    if [[ $? -ne 0 ]] || [[ -z "$DRY_RUN_RAW" ]]; then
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
    LOG_LEVEL_RAW=$( /usr/libexec/PlistBuddy -c "Print :logLevel" "$settingsPlist" 2>/dev/null )
    if [[ $? -ne 0 ]] || [[ -z "$LOG_LEVEL_RAW" ]] || ! [[ "$LOG_LEVEL_RAW" =~ ^[0-3]$ ]]; then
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

log_error() {
    echo "[$(get_timestamp)] ERROR: $*" >&2
    logger -p user.error "DiskEncrypter [ERROR]: $*"
}

log_warn() {
    echo "[$(get_timestamp)] WARNING: $*" >&2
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
    [[ "$expiresAt" =~ ^[0-9]+$ ]] || return 1
    [[ "$status" == "activating" ]] || [[ "$status" == "active" ]] || return 1
    [[ "$now" -lt "$expiresAt" ]] || return 1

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
    headingReadOnly=$( readSetting headingReadOnly "Mounted read-only to protect your data" )
    headingReadOnlyFailed=$( readSetting headingReadOnlyFailed "Could not make this disk read-only" )
    noteReadOnlyFailed=$( readSetting noteReadOnlyFailed "Files on this disk can still be changed, and **Keep Read-Only** can't protect it. Eject it, then reconnect it to try again." )
    secondaryButtonLabelNonEncryptable=$( readSetting secondaryButtonLabelNonEncryptable "Keep Read-Only" )
    exitButtonLabelNonEncryptable=$( readSetting exitButtonLabelNonEncryptable "Eject" )

    exitButtonLabel=$( readSetting exitButtonLabel "Eject" )

    ## Password text and REGEX requirements
    secondTitlePassword=$( readSetting secondTitlePassword "Enter the password you want to use to encrypt the removable media" )
    placeholderPassword=$( readSetting placeholderPassword "Enter password here" )
    secondTitlePasswordConfirm=$( readSetting secondTitlePasswordConfirm "Confirm the password" )
    placeholderPasswordConfirm=$( readSetting placeholderPasswordConfirm "Enter the same password again" )
    passwordMismatchMessage=$( readSetting passwordMismatchMessage "The passwords did not match, so the disk was not encrypted. It stays read-only. Reconnect it to try again." )
    secondaryButtonLabelPassword=$( readSetting secondaryButtonLabelPassword "Keep Read-Only" )
    passwordRegex=$( readSetting passwordRegex "^.{4,}$" )
    passwordRegexErrorMessage=$( readSetting passwordRegexErrorMessage "The provided password does not meet the requirements, please use at least 4 characters" )

    ## Hint text and REGEX requirements
    subTitleHint=$( readSetting subTitleHint "Optionally you can specify a hint, a password hint is a sort of reminder that helps the user remember their password." )
    mainButtonLabelHint=$( readSetting mainButtonLabelHint "Encrypt" )
    secondaryButtonLabelHint=$( readSetting secondaryButtonLabelHint "Encrypt w/o hint" )
    secondTitleHint=$( readSetting secondTitleHint "Enter the hint you want to set" )
    placeholderHint=$( readSetting placeholderHint "Enter hint here" )
    hintRegex=$( readSetting hintRegex "^.{6,}$" )
    hintRegexErrorMessage=$( readSetting hintRegexErrorMessage "The provided hint does not meet the requirements, please use a hint that contains at least 6 characters" )

    ## Progress bar text
    titleProgress=$( readSetting titleProgress "Disk Encryption Progress" )
    subTitleProgress=$( readSetting subTitleProgress "Please wait while the external disk is being encrypted." )
    mainButtonLabelProgress=$( readSetting mainButtonLabelProgress "Exit" )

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
        runDialogAsUser --title "$title" --message "$passwordMismatchMessage" \
            --icon "$iconPath" --button1text "OK" >/dev/null 2>&1
        return 0
    fi
    printf '%s' "$first"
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
    printf '%s' "**\"$volumeName\"**  ·  $format  ·  $volumeID\n\n$status\n\n$body"
}

runDialogAsUser() {
    # Run swiftDialog in the logged-in user's GUI session
    # This is critical when running as root via LaunchDaemon

    if [[ -n "$loggedInUserUID" ]]; then
        # Use launchctl asuser to run in user's GUI session
        /bin/launchctl asuser "$loggedInUserUID" sudo -u "$loggedInUser" "$notificationApp" "$@"
    else
        # Fallback to simple sudo -u
        /usr/bin/sudo -u "$loggedInUser" "$notificationApp" "$@"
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

mountReadOnly() {
    local VolumeID=$1
    local volumeName=$2

    log_info "Auto-mounting volume as read-only: $VolumeID ($volumeName)"

    # Unmount only this volume. unmountDisk would also unmount every other
    # volume on the same physical disk and leave them outside this run.
    log_operation "diskutil unmount" "$VolumeID"
    if [[ "$DRY_RUN" != "yes" ]]; then
        if ! diskutil unmount "$VolumeID" >/dev/null 2>&1; then
            log_error "Could not unmount $VolumeID ($volumeName); it may still be writable"
            record_enforcement_failure "$VolumeID" "unmount failed"
            return 1
        fi
    fi

    # Mount as read-only
    log_operation "diskutil mount readOnly" "$VolumeID"
    if [[ "$DRY_RUN" != "yes" ]]; then
        if ! diskutil mount readOnly "$VolumeID"; then
            log_error "Failed to mount $VolumeID as read-only"
            record_enforcement_failure "$VolumeID" "read-only mount failed"
            return 1
        fi

        # A successful command is not proof: read the mount state back.
        local writable
        writable=$(diskutil info -plist "$VolumeID" 2>/dev/null | /usr/bin/plutil -extract WritableVolume raw -o - - 2>/dev/null)
        if [[ "$writable" != "false" ]]; then
            log_error "$VolumeID ($volumeName) is not confirmed read-only after mounting (WritableVolume=${writable:-unknown})"
            record_enforcement_failure "$VolumeID" "not confirmed read-only"
            return 1
        fi
        log_info "Verified $VolumeID ($volumeName) is mounted read-only"
    fi

    return 0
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
            fi

            if [[ -n "$Passphrase" ]]; then
                log_verbose "Hint provided by user"
            else
                log_verbose "No hint provided by user"
            fi
        fi

        if [[ "$notifyUser" == "yes" ]] && [[ -f "$notificationApp" ]] && [[ -n "$Password" ]]; then

            if [[ "$DRY_RUN" != "yes" ]]; then
                # Include volume name in progress message
                progressMessage="Encrypting volume: \"$volumeName\" ($VolumeID)\n\n$subTitleProgress"
                runDialogAsUser --title "$titleProgress" --message "$progressMessage" --icon "$iconPath" --button1text "$mainButtonLabelProgress" --timer 60 --progresstext "Encrypting \"$volumeName\" ($VolumeID)..." &
                dialogPID=$!
                log_debug "Progress dialog PID: $dialogPID"
            fi

            log_operation "diskutil unmountDisk" "$VolumeID"
            [[ "$DRY_RUN" != "yes" ]] && diskutil unmountDisk "$VolumeID" 2>/dev/null

            log_operation "diskutil mount" "$VolumeID"
            [[ "$DRY_RUN" != "yes" ]] && diskutil mount "$VolumeID"

            log_operation "diskutil apfs encryptVolume" "$VolumeID -user disk"

            if [[ "$DRY_RUN" == "yes" ]]; then
                log_info "DRY RUN: Encryption would start for $VolumeID"
                encryptSuccess=true
            else
                if diskutil apfs encryptVolume "$VolumeID" -user "disk" -passphrase "$Password"; then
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

                    log_operation "diskutil unmountDisk" "$DiskID"
                    [[ "$DRY_RUN" != "yes" ]] && diskutil unmountDisk "$DiskID" 2>/dev/null

                    log_operation "diskutil apfs unlockVolume" "$VolumeID"

                    if [[ "$DRY_RUN" == "yes" ]] || diskutil apfs unlockVolume "$VolumeID" -passphrase "$Password"; then
                        log_operation "diskutil apfs setPassphraseHint" "$VolumeID"

                        if [[ "$DRY_RUN" != "yes" ]]; then
                            diskutil apfs setPassphraseHint "$VolumeID" -user "disk" -hint "$Passphrase"
                        fi

                        log_info "Passphrase hint set successfully"
                    else
                        log_warn "Failed to unlock volume for hint setting"
                    fi
                fi

                # Show success dialog instead of just killing progress dialog
                if [[ "$DRY_RUN" != "yes" ]]; then
                    kill $dialogPID 2>/dev/null
                    runDialogAsUser \
                        --title "Encryption Complete" \
                        --message "Volume \"$volumeName\" ($VolumeID) has been successfully encrypted.\n\nThe encryption process is running in the background and will complete shortly." \
                        --icon "$iconPath" \
                        --button1text "OK" \
                        --timer 10
                fi

                # Track this encrypted volume for summary
                track_encrypted_volume "$volumeName" "$VolumeID" "APFS"

                log_info "APFS disk encryption workflow completed successfully"
                return 0
            else
                log_error "Encryption failed for $VolumeID"
                if [[ "$DRY_RUN" != "yes" ]]; then
                    kill $dialogPID 2>/dev/null
                    runDialogAsUser \
                        --title "Encryption Failed" \
                        --message "Failed to encrypt volume \"$volumeName\" ($VolumeID).\n\nPlease check the system logs for details." \
                        --icon "$iconPath" \
                        --button1text "OK"
                fi
                return 1
            fi
        fi
        ;;
        2)
        log_info "$loggedInUser decided to keep $DiskID mounted as read-only"
        # Volume is already mounted read-only from discovery phase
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
            fi
        fi

        if [[ "$notifyUser" == "yes" ]] && [[ -f "$notificationApp" ]] && [[ -n "$Password" ]]; then

            if [[ "$DRY_RUN" != "yes" ]]; then
                # Include volume name in progress message
                progressMessage="Converting and encrypting volume: \"$volumeName\" ($VolumeID)\n\n$subTitleProgress"
                runDialogAsUser --title "$titleProgress" --message "$progressMessage" --icon "$iconPath" --button1text "$mainButtonLabelProgress" --timer 60 --progresstext "Converting and encrypting \"$volumeName\" ($VolumeID)..." &
                dialogPID=$!
            fi

            log_operation "diskutil unmountDisk" "$VolumeID"
            [[ "$DRY_RUN" != "yes" ]] && diskutil unmountDisk "$VolumeID" 2>/dev/null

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
                else
                    convertSuccess=false
                fi
            fi

            if [[ "$convertSuccess" == true ]]; then
                log_operation "diskutil apfs encryptVolume" "$NewVolumeID -user disk"

                if [[ "$DRY_RUN" == "yes" ]] || diskutil apfs encryptVolume "$NewVolumeID" -user "disk" -passphrase "$Password"; then
                    log_info "Encryption started successfully for $NewVolumeID"

                    if [[ -n "$Passphrase" ]]; then
                        sleep 5
                        log_operation "diskutil unmountDisk" "$NewDiskID"
                        [[ "$DRY_RUN" != "yes" ]] && diskutil unmountDisk "$NewDiskID" 2>/dev/null

                        if [[ "$DRY_RUN" == "yes" ]] || diskutil apfs unlockVolume "$NewVolumeID" -passphrase "$Password"; then
                            log_operation "diskutil apfs setPassphraseHint" "$NewVolumeID"
                            [[ "$DRY_RUN" != "yes" ]] && diskutil apfs setPassphraseHint "$NewVolumeID" -user "disk" -hint "$Passphrase"
                            log_info "Passphrase hint set successfully"
                        fi
                    fi

                    # Show success dialog instead of just killing progress dialog
                    if [[ "$DRY_RUN" != "yes" ]]; then
                        kill $dialogPID 2>/dev/null
                        runDialogAsUser \
                            --title "Encryption Complete" \
                            --message "Volume \"$volumeName\" ($NewVolumeID) has been successfully converted to APFS and encrypted.\n\nThe encryption process is running in the background and will complete shortly." \
                            --icon "$iconPath" \
                            --button1text "OK" \
                            --timer 10
                    fi

                    # Track this encrypted volume for summary
                    track_encrypted_volume "$volumeName" "$NewVolumeID" "HFS+ (Converted)"

                    log_info "HFS conversion and encryption workflow completed successfully"
                    return 0
                else
                    log_error "Encryption failed for $NewVolumeID"
                    if [[ "$DRY_RUN" != "yes" ]]; then
                        kill $dialogPID 2>/dev/null
                        runDialogAsUser \
                            --title "Encryption Failed" \
                            --message "Failed to encrypt volume \"$volumeName\" ($NewVolumeID).\n\nPlease check the system logs for details." \
                            --icon "$iconPath" \
                            --button1text "OK"
                    fi
                    return 1
                fi
            else
                log_error "APFS conversion failed"
                if [[ "$DRY_RUN" != "yes" ]]; then
                    kill $dialogPID 2>/dev/null
                    runDialogAsUser \
                        --title "Conversion Failed" \
                        --message "Failed to convert volume \"$volumeName\" ($VolumeID) to APFS.\n\nPlease check the system logs for details." \
                        --icon "$iconPath" \
                        --button1text "OK"
                fi
                return 1
            fi
        fi
        ;;
        2)
        log_info "$loggedInUser decided to keep $DiskID mounted as read-only"
        # Volume is already mounted read-only from discovery phase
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
        # Volume is already mounted read-only from discovery phase

        # Mark as processed to prevent re-triggering
        mark_as_processed "$VolumeID"

        return 2
        ;;
        *)
        # Any other exit code (e.g., dialog closed)
        log_info "Dialog closed by user for $DiskID ($volumeName), keeping read-only"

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

main() {
    # Try to acquire lock - exit silently if another instance is running
    if ! acquire_lock; then
        log_info "Another instance is running, exiting gracefully"
        exit 0
    fi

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
    log_info "Version: 2.4.8 (Hardened enforcement)"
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
                            log_info "Volume $VolumeID ($volumeName) is encrypted and locked, skipping"
                            continue
                        fi

                        # Check if this volume is already encrypted (Yes or Yes (Unlocked))
                        if echo "$volumeFileVaultLine" | grep -q "^Yes"; then
                            log_info "Volume $VolumeID ($volumeName) is already encrypted, skipping"
                            continue
                        fi

                        # Check if volume is mounted read-only
                        volumeMountInfo=$(diskutil info "$VolumeID" 2>/dev/null | grep "Volume Read-Only:" | sed 's/.*Volume Read-Only:[[:space:]]*//')
                        if [[ "$volumeMountInfo" =~ ^Yes ]]; then
                            log_info "Volume $VolumeID ($volumeName) is mounted read-only, skipping"
                            continue
                        fi

                        # Check if volume is not mounted at all
                        volumeMounted=$(diskutil info "$VolumeID" 2>/dev/null | grep "Mounted:" | sed 's/.*Mounted:[[:space:]]*//')
                        if [[ "$volumeMounted" == "No" ]]; then
                            log_info "Volume $VolumeID ($volumeName) is not mounted, skipping"
                            continue
                        fi

                        # Found an unencrypted volume (FileVault: No)
                        if [[ "$volumeFileVaultLine" == "No" ]]; then
                            log_info "Found unencrypted APFS volume: $VolumeID ($volumeName)"

                            if is_volume_write_exception_active "$VolumeID"; then
                                continue
                            fi

                            # Protect first. A failure is recorded by mountReadOnly and the volume is
                            # still queued so the user can eject or encrypt it.
                            if ! mountReadOnly "$VolumeID" "$volumeName"; then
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
                    log_info "Volume $VolumeID ($volumeName) is mounted read-only, skipping"
                    continue
                fi

                # Check if volume is not mounted at all
                volumeMounted=$(diskutil info "$VolumeID" 2>/dev/null | grep "Mounted:" | sed 's/.*Mounted:[[:space:]]*//')
                if [[ "$volumeMounted" == "No" ]]; then
                    log_info "Volume $VolumeID ($volumeName) is not mounted, skipping"
                    continue
                fi

                log_info "Found unencrypted HFS+ volume: $VolumeID ($volumeName)"

                if is_volume_write_exception_active "$VolumeID"; then
                    continue
                fi

                # Protect first. A failure is recorded by mountReadOnly and the volume is
                # still queued so the user can eject or encrypt it.
                if ! mountReadOnly "$VolumeID" "$volumeName"; then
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
                    log_info "Volume $VolumeID ($volumeName) is mounted read-only, skipping"
                    continue
                fi

                # Check if volume is not mounted at all
                volumeMounted=$(diskutil info "$VolumeID" 2>/dev/null | grep "Mounted:" | sed 's/.*Mounted:[[:space:]]*//')
                if [[ "$volumeMounted" == "No" ]]; then
                    log_info "Volume $VolumeID ($volumeName) is not mounted, skipping"
                    continue
                fi

                log_info "Found non-encryptable volume: $VolumeID ($volumeName)"

                if is_volume_write_exception_active "$VolumeID"; then
                    continue
                fi

                # Protect first. A failure is recorded by mountReadOnly and the volume is
                # still queued so the user can eject or encrypt it.
                if ! mountReadOnly "$VolumeID" "$volumeName"; then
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
            log_warn "No supported unencrypted partitions found on $DiskID"
            log_debug "Storage info: $StorageInfo"
        fi

    done <<< "$AllRemovableDisks"

    # Report discovery results
    log_info "========================================="
    log_info "Discovery complete: Found ${#UNENCRYPTED_QUEUE[@]} unencrypted volume(s)"
    log_info "========================================="

    # Exit if no unencrypted volumes found
    if [[ ${#UNENCRYPTED_QUEUE[@]} -eq 0 ]]; then
        log_info "No unencrypted volumes need a decision"
        exit 0
    fi

    if [[ "$NO_CONSOLE_USER" == "yes" ]]; then
        log_info "No console user: ${#UNENCRYPTED_QUEUE[@]} volume(s) left read-only; dialogs skipped"
        exit 0
    fi

    # Show what was found
    log_info "Unencrypted volumes found:"
    for entry in "${UNENCRYPTED_QUEUE[@]}"; do
        IFS='|' read -r volType diskID volumeID volName <<< "$entry"
        log_info "  - \"$volName\" ($volumeID) [$volType]"
    done

    # PHASE 2: Processing - encrypt each volume in the queue
    log_info "========================================="
    log_info "Phase 2: Processing unencrypted volumes"
    log_info "========================================="

    local queueIndex=0
    local queueTotal=${#UNENCRYPTED_QUEUE[@]}

    for entry in "${UNENCRYPTED_QUEUE[@]}"; do
        queueIndex=$((queueIndex + 1))
        IFS='|' read -r volType diskID volumeID volName <<< "$entry"

        log_info "========================================="
        log_info "Processing volume $queueIndex of $queueTotal"
        log_info "Volume: \"$volName\" ($volumeID) [$volType]"
        log_info "========================================="

        case "$volType" in
            APFS)
                processAPFSDisk "$diskID" "$volumeID" "$volName"
                ;;
            HFS)
                processHFSDisk "$diskID" "$volumeID" "$volName"
                ;;
            NonEncryptable)
                processNonEncryptableDisk "$diskID" "$volumeID" "$volName"
                ;;
        esac
    done

    log_info "========================================="
    log_info "All volumes processed"
    log_info "Script execution completed"
    log_info "========================================="

    # Show summary dialog if volumes were encrypted
    if [[ ${#ENCRYPTED_VOLUMES[@]} -gt 0 ]]; then
        show_encryption_summary
    fi
}

main
