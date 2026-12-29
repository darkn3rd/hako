#!/usr/bin/env bash
# Tests for fetch-source.sh. They need no network and no downloads: a
# stand-in curl copies a small local file, and records each call. Everything
# happens in a temporary directory whose name contains spaces.
#
#   scripts/test-fetch-source.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
tmpdir=${TMPDIR:-/tmp}   # ends in / on macOS, and paths are compared below
work=$(mktemp -d "${tmpdir%/}/hako fetch test.XXXXXX") || exit 1
trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT

sha() { # BITS FILE
  if command -v "sha${1}sum" >/dev/null; then "sha${1}sum" < "$2"; else shasum -a "$1" < "$2"; fi | awk '{ print $1 }'
}

mkdir "$work/bin"
cat > "$work/bin/curl" <<'STUB'
#!/usr/bin/env bash
# MODE: ok, slow, hang (half the file, then wait), fail, or full (no space).
while [ "$#" -gt 1 ]; do [ "$1" != -o ] || out=$2; shift; done
echo "$1" >> "$CALLS"
case $MODE in
  ok)   cat "$IMAGE" > "$out" ;;
  slow) head -c 1000 "$IMAGE" > "$out"; sleep 1; cat "$IMAGE" > "$out" ;;
  hang) head -c 1000 "$IMAGE" > "$out"; : > "$CALLS.started"; exec sleep 30 ;;
  fail) head -c 1000 "$IMAGE" > "$out"; exit 22 ;;
  full) case $out in "$FULL_DIR"/*) exit 23 ;; esac; cat "$IMAGE" > "$out" ;;
esac
STUB
chmod +x "$work/bin/curl"
export PATH="$work/bin:$PATH"

awk 'BEGIN { for (i = 0; i < 20000; i++) print "image one", i }' > "$work/one"
awk 'BEGIN { for (i = 0; i < 20000; i++) print "image two", i }' > "$work/two"
one=$(sha 256 "$work/one") two=$(sha 256 "$work/two") one512=$(sha 512 "$work/one")
url=https://example.com/latest/image.qcow2

failed=0 n=0
check() { # DESCRIPTION COMMAND...
  local what=$1; shift
  if "$@"; then echo "ok    $test: $what"; else echo "FAIL  $test: $what"; failed=$((failed + 1)); fi
}

# Each test starts with an empty home directory and share.
start() {
  test=$1 n=$((n + 1))
  dir="$work/$n" CALLS="$work/$n/calls" MODE=ok IMAGE="$work/one" FULL_DIR=
  export CALLS MODE IMAGE FULL_DIR HOME="$dir/home dir"
  mkdir -p "$HOME" "$dir/my share"
  : > "$CALLS"
  unset HAKO_SOURCE_DIR XDG_CACHE_HOME
  area="$HOME/.cache/hako/sources"
}
fetch() { out=$("$here/fetch-source.sh" "$@" 2> "$dir/err"); status=$?; }

calls()    { [ "$(wc -l < "$CALLS" | tr -d ' ')" = "$1" ]; }
succeeds() { [ "$status" = 0 ]; }
fails()    { [ "$status" != 0 ] && [ -z "$out" ]; }
in_dir()   { case $out in "$1"/*) ;; *) return 1 ;; esac; }
content()  { cmp -s "$out" "$1"; }
says()     { grep -qF -- "$1" "$dir/err"; }
files()    { [ "$(find "$1" -type f | wc -l | tr -d ' ')" = "$2" ]; }

start "miss, then hit"
fetch "$url" "sha256:$one"
check "downloads into the default directory" in_dir "$area"
check "right content" content "$work/one"
fetch "$url" "sha256:$one"
check "second run succeeds" succeeds
check "one download in all" calls 1
check "no temporary file left" files "$area" 1

start "sha512, bare and upper case checksums"
fetch "$url" "sha512:$one512"; check "sha512" content "$work/one"
fetch "$url" "$one512"; check "bare sha512" succeeds
fetch "$url" "$one"; check "bare sha256" content "$work/one"
fetch "$url" "sha256:$(printf '%s' "$one" | tr 'a-f' 'A-F')"; check "upper case" succeeds
check "one download per checksum" calls 2

start "same URL, new content"
fetch "$url" "sha256:$one"
IMAGE="$work/two"
fetch "$url" "sha256:$two"
check "serves the new image" content "$work/two"
check "downloaded again" calls 2

start "bad checksum in the download"
IMAGE="$work/two"
fetch "$url" "sha256:$one"
check "fails" fails
check "says so" says "sha256 mismatch"
check "keeps nothing" files "$area" 0

start "damaged file in the directory"
fetch "$url" "sha256:$one"
echo damage >> "$out"
fetch "$url" "sha256:$one"
check "replaced by a good copy" content "$work/one"
check "says so" says "ignoring"
check "downloaded again" calls 2

start "failed download"
MODE=fail
fetch "$url" "sha256:$one"
check "fails" fails
check "keeps nothing" files "$area" 0

for signal in TERM KILL; do
  start "download interrupted by SIG$signal"
  MODE=hang
  # A process group of its own, so that the signal reaches curl too.
  set -m
  "$here/fetch-source.sh" "$url" "sha256:$one" > "$dir/out" 2> "$dir/err" &
  pid=$!
  set +m
  i=0; while [ ! -e "$CALLS.started" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  kill -s "$signal" -- "-$pid"
  wait "$pid" 2>/dev/null
  if [ "$signal" = KILL ]; then
    check "leaves only a .partial- file" files "$area" 1
    touch -t 202001010000 "$area"/.partial-*
  else
    check "keeps nothing" files "$area" 0
  fi
  MODE=ok
  fetch "$url" "sha256:$one"
  check "next run downloads it" content "$work/one"
  check "nothing else left" files "$area" 1
done

start "four runs at once"
export HAKO_SOURCE_DIR="$dir/my share"
MODE=slow
pids=
for i in 1 2 3 4; do
  "$here/fetch-source.sh" "$url" "sha256:$one" > "$dir/out$i" 2> "$dir/err$i" &
  pids="$pids $!"
done
ok=0
for pid in $pids; do wait "$pid" && ok=$((ok + 1)); done
check "all succeed" [ "$ok" = 4 ]
for i in 1 2 3 4; do out=$(cat "$dir/out$i"); check "run $i has the right content" content "$work/one"; done
check "one file in the share" files "$HAKO_SOURCE_DIR" 1

start "HAKO_SOURCE_DIR"
export HAKO_SOURCE_DIR="$dir/my share"
fetch "$url" "sha256:$one"
check "used instead of the default" in_dir "$dir/my share"
HOME="$dir/other home"
fetch "$url" "sha256:$one"
check "shared with another user" calls 1

start "HAKO_SOURCE_DIR is missing"
export HAKO_SOURCE_DIR="$dir/not mounted"
fetch "$url" "sha256:$one"
check "falls back to the default" in_dir "$area"
check "says so" says "HAKO_SOURCE_DIR=$dir/not mounted is not a directory"
check "does not create it" [ ! -e "$dir/not mounted" ]

start "HAKO_SOURCE_DIR is read-only"
export HAKO_SOURCE_DIR="$dir/my share"
fetch "$url" "sha256:$one"
chmod a-w "$dir/my share"
if ( : > "$dir/my share/probe" ) 2>/dev/null; then
  echo "skip  $test: this user or file system ignores the read-only mode"
else
  fetch "$url" "sha256:$one"
  check "hit is still used" in_dir "$dir/my share"
  IMAGE="$work/two"
  fetch "$url" "sha256:$two"
  check "miss goes to the default" in_dir "$area"
  check "says so" says "cannot write to $dir/my share"
fi

start "HAKO_SOURCE_DIR is full"
export HAKO_SOURCE_DIR="$dir/my share"
MODE=full FULL_DIR="$dir/my share"
fetch "$url" "sha256:$one"
check "falls back to the default" in_dir "$area"
check "keeps nothing in the share" files "$dir/my share" 0

start "nowhere to write"
: > "$dir/file"
export XDG_CACHE_HOME="$dir/file"
fetch "$url" "sha256:$one"
check "fails" fails
check "says so" says "no directory to keep"

start "left to Packer"
for args in "$url none" "$url file:https://example.com/SUMS" "$url sha256:abc" "$url md5:$one" "/images/a.qcow2 sha256:$one" "file:///images/a.qcow2 none"; do
  # shellcheck disable=SC2086 # two words
  fetch $args
  check "$args" [ "$out" = "${args% *}" ]
done
fetch "$url" ""
check "$url with no checksum" [ "$out" = "$url" ]
check "no downloads" calls 0

[ "$failed" = 0 ] || { echo "$failed failed" >&2; exit 1; }
echo "all passed"
