#!/usr/bin/env bash
# Print the path of a verified local copy of a source image, downloading it
# only when no copy with the right checksum exists yet:
#
#   scripts/fetch-source.sh URL CHECKSUM(sha256:HEX|sha512:HEX|HEX)
#   -> /home/me/.cache/hako/sources/3deac6366b7ab3a2-ubuntu-26.04-server-cloudimg-amd64.img
#
# Copies are kept in HAKO_SOURCE_DIR, an existing directory that can be on a
# file share, or by default in a per-user directory:
# ${XDG_CACHE_HOME:-~/.cache}/hako/sources. When HAKO_SOURCE_DIR is missing
# or read-only, the default directory is used for what it cannot provide.
#
# The name starts with the checksum, so a new image published under the same
# URL gets a file of its own. Every use checks the whole file again.
#
# There are no locks, since file shares may not support them. Each run
# downloads to a name of its own and renames the file once it is verified.
# Runs that need the same missing image at the same time each download it.
#
# An image that cannot be kept by checksum is left to Packer: for a local
# file, or a checksum that is not a sha256 or sha512 value (none, file:URL),
# URL is printed unchanged. Messages go to stderr.
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 URL CHECKSUM" >&2
  exit 2
fi
url=$1 checksum=$2

say() { echo "source image: $*" >&2; }

pass_through() {
  say "$1, so Packer reads $url itself"
  printf '%s\n' "$url"
  exit 0
}

case $url in
  http://*|https://*) ;;
  *) pass_through "not an http(s) URL" ;;
esac

hex=$(printf '%s' "${checksum#sha*:}" | tr 'A-F' 'a-f')
case $checksum in
  sha256:*) bits=256 ;;
  sha512:*) bits=512 ;;
  *) case ${#hex} in 64) bits=256 ;; 128) bits=512 ;; *) bits=0 ;; esac ;;
esac
case $hex in *[!0-9a-f]*) bits=0 ;; esac
if [ "$bits" = 0 ] || [ "${#hex}" -ne $((bits / 4)) ]; then
  pass_through "no sha256 or sha512 value in the checksum \"$checksum\""
fi

name=${url%%[?#]*}
name=$(printf '%s' "${name##*/}" | tr -c 'A-Za-z0-9._-' '_')
name=$(printf '%.16s' "$hex")-$name
partial=.partial-$(uname -n)-$$-$RANDOM

digest() {
  if command -v "sha${bits}sum" >/dev/null; then
    "sha${bits}sum" < "$1"
  else
    shasum -a "$bits" < "$1"
  fi | awk '{ print $1 }'
}

# True if $1 is a file with the wanted checksum. Leaves what it found in $got.
got=
verified() {
  [ -f "$1" ] || return 1
  got=$(digest "$1" 2>/dev/null) || got=unreadable
  [ "$got" = "$hex" ]
}

tmp=
trap '[ -z "$tmp" ] || rm -f "$tmp"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

shared=${HAKO_SOURCE_DIR:-}
default=${XDG_CACHE_HOME:-${HOME:?}/.cache}/hako/sources
dirs=()
if [ -n "$shared" ]; then
  # Never created here: a missing directory is probably a share that is not
  # mounted, and creating it would fill the local disk under the mount point.
  if abs=$(cd "$shared" 2>/dev/null && pwd); then
    dirs=("$abs")
  else
    say "HAKO_SOURCE_DIR=$shared is not a directory that can be opened (is the share mounted? if it is new, create it); using $default"
  fi
fi
if mkdir -p "$default" 2>/dev/null && abs=$(cd "$default" 2>/dev/null && pwd); then
  dirs+=("$abs")
fi

for dir in ${dirs[@]+"${dirs[@]}"}; do
  if verified "$dir/$name"; then
    say "using $dir/$name"
    printf '%s\n' "$dir/$name"
    exit 0
  elif [ -e "$dir/$name" ]; then
    say "ignoring $dir/$name: sha$bits is $got, expected $hex"
  fi
done

progress=(-sS)
[ ! -t 2 ] || progress=(--progress-bar)

for dir in ${dirs[@]+"${dirs[@]}"}; do
  tmp=$dir/$partial
  if ! { : > "$tmp"; } 2>/dev/null; then
    say "cannot write to $dir"
    tmp=
    continue
  fi
  # Left behind by runs that were killed. A running download is never this old.
  find "$dir" -maxdepth 1 -type f -name '.partial-*' -mtime +1 -exec rm -f {} + 2>/dev/null || true

  say "downloading $url to $dir"
  status=0
  curl -fL --retry 3 --connect-timeout 30 "${progress[@]}" -o "$tmp" "$url" >&2 || status=$?
  if [ "$status" = 23 ]; then
    say "could not write the download to $dir (is it full?)"
    rm -f "$tmp" || true
    tmp=
    continue
  elif [ "$status" != 0 ]; then
    say "download failed (curl exit status $status): $url"
    exit 1
  fi
  if ! verified "$tmp"; then
    say "sha$bits mismatch for $url: got $got, expected $hex; the download was deleted"
    exit 1
  fi

  # Another run may have finished first, and a share can refuse to replace a
  # file that is in use: a verified copy is as good as this one.
  if ! verified "$dir/$name" && ! mv -f "$tmp" "$dir/$name" 2>/dev/null && ! verified "$dir/$name"; then
    say "cannot rename the download to $dir/$name"
    rm -f "$tmp" || true
    tmp=
    continue
  fi
  printf '%s\n' "$dir/$name"
  exit 0
done

say "no directory to keep $url in: make $default writable, or set HAKO_SOURCE_DIR to a directory that is"
exit 1
