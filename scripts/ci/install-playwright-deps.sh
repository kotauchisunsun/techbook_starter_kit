#!/usr/bin/env bash
# Install the lockfile's Playwright dependencies on the Ubuntu 24.04 CI runner.
set -euo pipefail
export LC_ALL=C

. /etc/os-release
if [[ "$ID:$VERSION_ID" != ubuntu:24.04 || "$(dpkg --print-architecture)" != amd64 ]]; then
  echo "This helper supports Ubuntu 24.04 amd64 only." >&2
  exit 1
fi

pw=./node_modules/.bin/playwright
browsers=(chromium-headless-shell webkit)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# Bootstrap only the downloader; the larger set of browser dependencies uses apt-fast.
sudo apt-get -o Acquire::Retries=1 update
sudo apt-get -o Acquire::Retries=1 install -y --no-install-recommends aria2
curl --fail --silent --show-error --location --retry 2 --max-time 30 \
  https://raw.githubusercontent.com/ilikenwf/apt-fast/94777b8f9b36a0ac04183f69ab38ca8396b863aa/apt-fast \
  -o "$scratch/apt-fast"
printf '%s  %s\n' 9a00203a37ce14df80be8ef65da64c5de1880ce07c80e614b6481f6a282fa40b \
  "$scratch/apt-fast" | sha256sum --check
sudo install -m 0755 "$scratch/apt-fast" /usr/local/bin/apt-fast
# Keep APT sources/signing, including security. These are alternate pool URLs only.
sudo tee /usr/local/etc/apt-fast.conf >/dev/null <<'EOF'
MIRRORS=('http://azure.archive.ubuntu.com/ubuntu,https://archive.ubuntu.com/ubuntu,https://mirror.math.princeton.edu/pub/ubuntu,https://mirrors.mit.edu/ubuntu,https://mirrors.kernel.org/ubuntu,https://mirror.us.leaseweb.net/ubuntu,http://archive.ubuntu.com/ubuntu,https://azure.archive.ubuntu.com/ubuntu')
_MAXNUM=6
_MAXCONPERSRV=1
_SPLITCON=4
_MINSPLITSZ=1M
_DOWNLOADER='aria2c --no-conf -c -j ${_MAXNUM} -x ${_MAXCONPERSRV} -s ${_SPLITCON} --min-split-size=${_MINSPLITSZ} --uri-selector=inorder --connect-timeout=10 --timeout=25 --max-tries=2 --max-file-not-found=1 --summary-interval=0 --console-log-level=warn ${APT_FAST_TRACE:+--log=/tmp/ci-playwright-apt-fast.log --log-level=debug} -i ${DLLIST}'
EOF

# Playwright's supported dry run asks APT what would be installed. On this
# Playwright version it exits 1 for a missing list; propagate unrelated failures.
status=0
plan=$("$pw" install-deps --dry-run "${browsers[@]}" 2>&1) || status=$?
packages=()
if (( status != 0 )); then
  header=$(printf '%s\n' "$plan" | sed -nE 's/^Missing system dependencies \(([0-9]+)\):$/\1/p')
  mapfile -t packages < <(printf '%s\n' "$plan" | sed -nE 's/^  ([a-z0-9][a-z0-9+.-]*(:[a-z0-9-]+)?)$/\1/p')
  if [[ "$status" != 1 || -z "$header" || "${#packages[@]}" != "$header" ]]; then
    printf '%s\n' "$plan" >&2
    exit "$status"
  fi
fi
printf 'Playwright OS dependency packages to install: %s\n' "${#packages[@]}"
sudo env "APT_FAST_TRACE=${APT_FAST_TRACE:-}" /usr/local/bin/apt-fast \
  install -y --no-install-recommends "$@" "${packages[@]}"
"$pw" install-deps --dry-run "${browsers[@]}"
