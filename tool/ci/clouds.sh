#!/bin/bash
# Writes clouds.json: what the app is registered under with Google, Microsoft and
# Dropbox, from the environment. A value pasted with a line break or a space
# around it is still the same value.
set -euo pipefail
cd "$(dirname "$0")/../.."
sep='{'
for name in GOOGLE_CLIENT_ID GOOGLE_CLIENT_SECRET MICROSOFT_CLIENT_ID DROPBOX_APP_KEY; do
  value=$(printf '%s' "${!name:-}" | tr -d '[:space:]')
  case $value in *[!A-Za-z0-9._-]*) echo "$name has characters that do not belong in it" >&2; exit 1 ;; esac
  printf '%s"%s":"%s"' "$sep" "$name" "$value"
  sep=','
  if [ -n "$value" ]; then echo "$name is set" >&2; else echo "$name is empty" >&2; fi
done > clouds.json
echo '}' >> clouds.json
