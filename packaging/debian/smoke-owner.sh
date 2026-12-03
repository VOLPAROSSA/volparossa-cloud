#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Run as the disposable Debian owner after unpacking the built payload.
set -eu
test "$(id -u)" -ne 0
umask 077
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' HUP INT TERM
cd "$work"
volparossa-cloud --help
printf 'owner recovery fixture\n' > source
printf '{"url":"https://cloud.example.invalid/dav/fixture","size":%s,"etag":"\\"fixture\\"","lastModified":null}\n' \
    "$(stat -c %s source)" > metadata.json
python3 -I -B /usr/lib/volparossa-cloud/scripts/private_file.py encrypt \
    --source "$work/source" --metadata "$work/metadata.json" --output "$work/bundle" >/dev/null
volparossa-cloud cloud-file restore-local --bundle "$work/bundle" \
    --cipher "$work/bundle/file.pgp" --output "$work/recovered" > restore.json
cmp source recovered/content.bin
jq -e '.restored and .openpgp_integrity_verified and .manifest_verified' restore.json
test "$(stat -c %a recovered/content.bin)" = 600
chmod 0644 "$work/bundle/recovery.key"
if volparossa-cloud cloud-file restore-local --bundle "$work/bundle" \
    --cipher "$work/bundle/file.pgp" --output "$work/refused" 2> refusal.json; then exit 1; fi
jq -e '.code == "PRIVATE_FILE_OPERATION_FAILED"' refusal.json
test ! -e refused
printf 'PASS packaged restore-local recovered matching owner-private bytes and refused a world-readable key.\n'
