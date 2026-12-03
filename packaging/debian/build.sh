#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
set -eu
export LC_ALL=C TZ=UTC
umask 022

case "$#:${1:-}" in
    2:--preview|3:--build) ;;
    *) echo 'Usage: sh packaging/debian/build.sh --preview CORE_CHECKOUT | --build CORE_CHECKOUT NEW_OUTPUT_DIR' >&2; exit 64 ;;
esac
mode=$1
core=$(realpath -- "$2")
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P)
cd "$root"
revision=$(cat packaging/debian/core-revision)
pin=tests/integration/cloud-private-file-pins.json
reader=tests/integration/agent-private-task-code.py
git -C "$core" cat-file -e "$revision:$reader"
git -C "$core" show "$revision:$pin" | jq -e '.runtime | {version, url, bytes, sha256, files}'
version=$(sed -n 's/^Version: //p' packaging/debian/control)
dpkg --validate-version "$version"
deb="volparossa-cloud_${version}_amd64.deb"
output=${3:-}
set -- src/*.mjs scripts/cloud-file.mjs scripts/cloud-catalog.mjs scripts/cloud-serve.mjs \
    scripts/recovery-web-assets.mjs scripts/private_file.py scripts/private_catalog.py scripts/upload_lock.py \
    vendor/volparossa-image/core-storage.mjs vendor/volparossa-image/immich_snapshot.py \
    vendor/volparossa-image/LICENSE third_party/volparossa-image-source.json \
    third_party/opencloud-web-ui.json patches/opencloud-web-owner-recovery.patch
for file do test -f "$file" && test ! -L "$file" || exit 66; done
printf '%s\n' "$deb" "$@"
[ "$mode" = --build ] || exit 0

# Only the disposable Debian package job acquires or builds executable inputs.
test "${GITHUB_ACTIONS:-}:${RUNNER_ENVIRONMENT:-}" = true:github-hosted
test -f /.dockerenv
test "$(dpkg --print-architecture)" = amd64
# shellcheck source=/dev/null
test "$(. /etc/os-release && echo "$ID:$VERSION_ID")" = debian:13
output=$(realpath -m -- "$output")
mkdir -- "$output"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' HUP INT TERM
stage=$work/package
base=$stage/usr/lib/volparossa-cloud
doc=$stage/usr/share/doc/volparossa-cloud
install -Dm0644 packaging/debian/control "$stage/DEBIAN/control"
install -Dm0755 packaging/debian/volparossa-cloud "$stage/usr/bin/volparossa-cloud"
for file do install -Dm0644 "$file" "$base/$file"; done
install -Dm0644 LICENSE "$doc/copyright"
install -m0644 THIRD_PARTY_LICENSES.md docs/PRIVATE_FILES.md docs/OFFLINE_READ.md docs/OWNER_UPLOADS.md "$doc/"

# Read these exact Git objects even when the caller uses a different checkout.
git -C "$core" show "$revision:$pin" > "$work/pins.json"
git -C "$core" show "$revision:$reader" > "$work/reader.py"
python3 -I -B - "$work" <<'PY'
import json
from pathlib import Path
import runpy
import sys
import tarfile

work = Path(sys.argv[1])
runtime = json.loads((work / 'pins.json').read_bytes())['runtime']
reader = runpy.run_path(str(work / 'reader.py'))
archive = work / 'node.tar.xz'
reader['fetch'](runtime['url'], archive, runtime)
with tarfile.open(archive, 'r:xz') as source:
    reader['extract_runtime'](source, work / 'runtime', runtime['files'])
PY
install -Dm0755 "$work/runtime/bin/node" "$base/bin/node"
install -m0644 "$work/runtime/LICENSE" "$doc/Node-LICENSE"
SOURCE_DATE_EPOCH=$(git log -1 --format=%ct)
export SOURCE_DATE_EPOCH
dpkg-deb --root-owner-group -Zxz --build "$stage" "$work/$deb"
install -m0644 "$work/$deb" "$output/$deb"
(cd "$output" && sha256sum "$deb" > SHA256SUMS)
