#!/usr/bin/env bash
# CI-only bootstrap for apt-fast on a fresh ubuntu-slim runner.
set -euo pipefail
export LC_ALL=C DEBIAN_FRONTEND=noninteractive

# shellcheck disable=SC1091
. /etc/os-release
if [[ "$EUID" != 0 || "$ID:$VERSION_ID" != ubuntu:24.04 || "$(dpkg --print-architecture)" != amd64 ]]; then
  echo "Run as root on Ubuntu 24.04 amd64." >&2
  exit 1
fi

# APT's mirror+file transport works for apt-get, but apt-fast only passes
# HTTP(S)/FTP URIs to aria2. Use the same Azure archive directly for the
# Ubuntu archive entries only; don't change suites, Signed-By or security.
for source in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
  [[ -f "$source" ]] || continue
  if grep -Fq 'mirror+file:/etc/apt/apt-mirrors.txt' "$source"; then
    sed -i 's|mirror+file:/etc/apt/apt-mirrors\.txt|http://azure.archive.ubuntu.com/ubuntu|g' "$source"
    echo "Use direct Azure archive URL in $source"
  fi
done

apt-get -o Acquire::Retries=1 update
apt-get -o Acquire::Retries=1 install -y --no-install-recommends aria2

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
curl --fail --silent --show-error --location --retry 2 --max-time 30 \
  https://raw.githubusercontent.com/ilikenwf/apt-fast/94777b8f9b36a0ac04183f69ab38ca8396b863aa/apt-fast \
  -o "$scratch/apt-fast"
printf '%s  %s\n' 9a00203a37ce14df80be8ef65da64c5de1880ce07c80e614b6481f6a282fa40b \
  "$scratch/apt-fast" | sha256sum --check
install -m 0755 "$scratch/apt-fast" /usr/local/bin/apt-fast
install -D -m 0755 "$(dirname -- "${BASH_SOURCE[0]}")/apt-fast-deb-cache.sh" /usr/local/libexec/techbook-apt-fast-deb-cache

cat > /usr/local/etc/apt-fast.conf <<'EOF'
# Alternate pool URLs; package hashes still come from the signed APT index.
MIRRORS=('http://azure.archive.ubuntu.com/ubuntu,http://archive.ubuntu.com/ubuntu,http://mirror.math.princeton.edu/pub/ubuntu,http://mirrors.mit.edu/ubuntu,https://archive.ubuntu.com/ubuntu,https://azure.archive.ubuntu.com/ubuntu')
_MAXNUM=8
_MAXCONPERSRV=2
_SPLITCON=4
_MINSPLITSZ=1M

# Most debs are too small for Range splitting. Rotate their first-choice
# mirror so that different packages can still use different hosts together.
prepare_apt_fast_uris() {
  awk -F '\t' '
    /^https?:\/\// {
      start = records++ % NF
      for (i = 0; i < NF; i++)
        printf "%s%s", $((start+i)%NF+1), (i == NF-1 ? "\n" : "\t")
      next
    }
    /^ checksum=sha-256=/ && length($0) == 82 { hashes++ }
    { print }
    END {
      printf "apt-fast aria2 plan: %d packages, %d SHA-256 entries\n", records, hashes > "/dev/stderr"
      if (records != hashes || records != expected) exit 1
    }
  ' expected="${APT_FAST_EXPECTED}" "$DLLIST" > "$DLLIST.rotated"
}

# Count successful GET responses by the host on the same aria2 connection.
print_apt_fast_hosts() {
  awk '
    /CUID#[0-9]+ - Requesting:/ {
      match($0, /CUID#[0-9]+/); id=substr($0,RSTART,RLENGTH)
      delete hosts[id]; getline; get=($0 ~ /^GET /); next
    }
    get && /^Host: / { sub(/^Host: /,""); sub(/\r$/,""); hosts[id]=$0; get=0 }
    /CUID#[0-9]+ - Response received:/ {
      match($0, /CUID#[0-9]+/); key=substr($0,RSTART,RLENGTH)
      getline
      if (key in hosts && $0 ~ /^HTTP\/[0-9.]+ 20[06] /) {
        split($0,status," "); count[hosts[key],status[2]]++
      }
    }
    END {
      for (k in count) {
        split(k,a,SUBSEP)
        printf "apt-fast received: %s HTTP %s x%d\n", a[1],a[2],count[k]
      }
    }
  ' "$DLLIST.network" | sort
}

# The first token must be aria2c for apt-fast's checksum capability probe.
_DOWNLOADER='aria2c -v >/dev/null || exit $?; prepare_apt_fast_uris || exit $?; plan="$DLLIST.rotated"; if [ -n "${APT_FAST_DEB_CACHE:-}" ]; then /usr/local/libexec/techbook-apt-fast-deb-cache restore "$plan" "$APT_FAST_DEB_CACHE" > "$DLLIST.misses" || exit $?; plan="$DLLIST.misses"; fi; if [ -s "$plan" ]; then aria2c --no-conf -c -j ${_MAXNUM} -x ${_MAXCONPERSRV} -s ${_SPLITCON} --min-split-size=${_MINSPLITSZ} --uri-selector=inorder --connect-timeout=8 --timeout=20 --max-tries=5 --retry-wait=1 --summary-interval=0 --console-log-level=warn --log="${DLLIST}.network" --log-level=info -i "$plan"; result=$?; if [ -f "$DLLIST.network" ]; then print_apt_fast_hosts; fi; if [ "$result" != 0 ]; then printf "apt-fast aria2 failed (%s); not falling back silently\n" "$result" >&2; exit "$result"; fi; if [ -n "${APT_FAST_DEB_CACHE:-}" ]; then /usr/local/libexec/techbook-apt-fast-deb-cache save "$plan" "$APT_FAST_DEB_CACHE" || exit $?; fi; fi'
EOF
