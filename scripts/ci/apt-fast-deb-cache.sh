#!/usr/bin/env bash
# Cache transport only: each entry must match the SHA-256 in the current signed APT plan.
set -euo pipefail
export LC_ALL=C

mode=$1
plan=$2
cache=$3
case "$mode" in restore|save) ;; *) exit 2 ;; esac
mkdir -p -- "$cache"

matches() {
  local got
  got=$(sha256sum < "$1") || return 1
  [[ ${got%% *} == "$2" ]]
}

uri= digest= hit=0 miss=0
while IFS= read -r line; do
  case "$line" in
    ''|'#'*) continue ;;
    http://*|https://*)
      [[ -z "$uri" ]]
      uri=$line
      ;;
    ' checksum=sha-256='*)
      [[ -n "$uri" && -z "$digest" ]]
      digest=${line#' checksum=sha-256='}
      [[ "$digest" =~ ^[a-f0-9]{64}$ ]]
      ;;
    ' out='*)
      filename=${line#' out='}
      [[ -n "$uri" && -n "$digest" && "$filename" =~ ^[a-zA-Z0-9][a-zA-Z0-9._+~:%-]*\.d?deb$ ]]
      entry="$cache/$digest.deb"
      if [[ "$mode" == restore ]]; then
        # Stage a normal file before validating it. Do not use symlinks from a restored cache.
        if [[ -f "$entry" && ! -L "$entry" ]] &&
          cp --remove-destination -- "$entry" "$filename" && matches "$filename" "$digest"; then
          rm -f -- "$filename.aria2"
          hit=$((hit + 1))
        else
          rm -f -- "$filename"
          printf '%s\n checksum=sha-256=%s\n out=%s\n' "$uri" "$digest" "$filename"
          miss=$((miss + 1))
        fi
      else
        [[ -f "$filename" && ! -L "$filename" ]] && matches "$filename" "$digest"
        tmp=$(mktemp -- "$cache/.$digest.XXXXXX")
        install -m 0644 -- "$filename" "$tmp"
        mv -fT -- "$tmp" "$entry"
      fi
      uri= digest=
      ;;
    *) printf 'Unexpected line in apt-fast download plan.\n' >&2; exit 1 ;;
  esac
done < "$plan"
[[ -z "$uri" && -z "$digest" ]]
if [[ "$mode" == restore ]]; then
  printf 'apt-fast deb cache: %s hit, %s to download\n' "$hit" "$miss" >&2
fi
