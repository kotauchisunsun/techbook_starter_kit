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

# Route only Playwright's elevated APT install. The CLI itself still runs
# unprivileged and decides which packages to install from its locked version.
if [[ -n "${1:-}" ]]; then
  sudo env "APT_FAST_TRACE=${APT_FAST_TRACE:-}" /usr/local/bin/apt-fast \
    install -y --no-install-recommends -o Acquire::ForceHash=SHA256 "$@"
fi
mkdir "$scratch/bin"
cat > "$scratch/bin/sudo" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$#" != 4 || "$1" != -- || "$2" != sh || "$3" != -c ]]; then
  echo "Unexpected Playwright privilege escalation; apt-fast was not used." >&2
  exit 1
fi
exec /usr/bin/sudo -- /usr/bin/env \
  "PATH=${0%/*}:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
  "APT_FAST_TRACE=${APT_FAST_TRACE:-}" /bin/sh -c "$4"
EOF
cat > "$scratch/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == install ]]; then
  touch "${0%/*}/apt-fast-used"
  export PATH=/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  exec /usr/local/bin/apt-fast install -o Acquire::ForceHash=SHA256 "${@:2}"
fi
exec /usr/bin/apt-get "$@"
EOF
chmod 0755 "$scratch/bin/sudo" "$scratch/bin/apt-get"
PATH="$scratch/bin:$PATH" "$pw" install-deps "${browsers[@]}"
test -f "$scratch/bin/apt-fast-used" || {
  echo "Playwright did not invoke the apt-fast shim." >&2
  exit 1
}
