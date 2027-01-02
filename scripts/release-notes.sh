#!/usr/bin/env bash
# Print release notes listing every box in a GitHub release, by architecture.
# make publish runs this after each upload, so the notes stay right when the
# boxes are uploaded one provider at a time, or arm64 and amd64 from
# different Macs.
#
#   scripts/release-notes.sh REPO TAG BOX VERSION SOURCE [WSL2_SOURCE]
#
# SOURCE completes "built from ...", e.g. "the Debian generic cloud image";
# each distro's Makefile sets it as IMAGE_SOURCE. WSL2_SOURCE is the same for
# the wsl2 box, which isn't made from that image. It is only named when the
# release has a wsl2 box.
set -euo pipefail

repo=$1 tag=$2 box=$3 version=$4 source=$5 wsl2_source=${6:-}

# Box files are named <name>-<version>-<provider>-<arch>.box: "<arch> <provider>"
# for each.
boxes=$(gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name' |
  sed -n 's/.*-\([a-z][a-z0-9]*\)-\([a-z0-9]*\)\.box$/\2 \1/p' | LC_ALL=C sort)

if [[ -n $wsl2_source ]] && grep -q ' wsl2$' <<<"$boxes"; then
  if grep -qv ' wsl2$' <<<"$boxes"; then
    source="$source (the wsl2 box from $wsl2_source)"
  else
    source=$wsl2_source
  fi
fi

printf 'Vagrant box %s %s, built from %s.\n\n' "$box" "$version" "$source"
printf '| Architecture | Providers |\n|---|---|\n'

# One row per architecture with its providers.
printf '%s\n' "$boxes" |
  LC_ALL=C awk '
    !NF        { next }
    $1 != arch { if (arch != "") print "| " arch " | " list " |"; arch = $1; list = $2; next }
               { list = list ", " $2 }
    END        { if (arch != "") print "| " arch " | " list " |" }'
