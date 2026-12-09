#!/bin/sh
set -eu
export DEBIAN_FRONTEND=noninteractive LC_ALL=C

# Extra packages are optional. --only installs only the supplied packages.
if [ "${1:-}" = --only ]; then
  shift
else
  set -- fontconfig fonts-ipafont fonts-noto-cjk poppler-utils ghostscript unzip epubcheck "$@"
fi
[ "$#" -gt 0 ] || exit 0

case "${APT_INSTALLER:-apt-get}" in
  apt-get)
    apt-get update
    apt-get install -y --no-install-recommends "$@"
    ;;
  apt-fast)
    # install-apt-fast.sh already refreshed the signed package indexes.
    command -v apt-fast >/dev/null
    plan=$(apt-get --print-uris install -y --no-install-recommends -o Acquire::ForceHash=SHA256 "$@")
    expected=$(printf '%s\n' "$plan" | awk '
      /^'\''/ {
        n++
        if ($1 !~ /^'\''https?:\/\// || $4 !~ /^SHA256:[0-9a-f]+$/ || length($4) != 71) bad++
      }
      END { if (bad) exit 1; print n+0 }
    ') || {
      echo "APT produced an unsupported package URL or a missing SHA-256." >&2
      exit 1
    }
    printf 'APT resolved %s packages for apt-fast\n' "$expected"
    APT_FAST_EXPECTED="$expected" apt-fast install -y --no-install-recommends -o Acquire::ForceHash=SHA256 "$@"
    ;;
  *)
    echo "Unsupported APT_INSTALLER; expected apt-get or apt-fast." >&2
    exit 1
    ;;
esac
