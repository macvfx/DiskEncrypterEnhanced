#!/bin/bash
# Installed /Applications app metadata only; not the running app/helper version.
export LC_ALL=C
app='/Applications/Disk Encrypter Access.app'
plist="$app/Contents/Info.plist"
if [[ ! -e "$app" && ! -L "$app" ]]; then
    printf 'missing\n'
elif [[ -L "$app" ]]; then
    printf 'symlink-review\n'
elif [[ ! -r "$plist" ]]; then
    printf 'unreadable\n'
else
    version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$plist" 2>/dev/null)
    build=$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$plist" 2>/dev/null)
    if [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ && "$build" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
        printf '%s+%s\n' "$version" "$build"
    else
        printf 'unknown\n'
    fi
fi
exit 0
