#!/usr/bin/env bash
# Install the lockfile's Playwright dependencies on the Ubuntu 24.04 CI runner.
set -euo pipefail
export LC_ALL=C

pw=./node_modules/.bin/playwright
case "${PLAYWRIGHT_BROWSER:-both}" in
  both) browsers=(chromium-headless-shell webkit) ;;
  chromium-headless-shell|webkit) browsers=("$PLAYWRIGHT_BROWSER") ;;
  *) echo "Unsupported PLAYWRIGHT_BROWSER" >&2; exit 1 ;;
esac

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
sudo env APT_FAST_DEB_CACHE="${APT_FAST_DEB_CACHE:-}" APT_INSTALLER=apt-fast sh scripts/setup.sh "$@" "${packages[@]}"
"$pw" install-deps --dry-run "${browsers[@]}"
