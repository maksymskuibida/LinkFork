#!/usr/bin/env bash
# Searches the app's files and the built bundle for personal terms.
#   scan-personal.sh <terms file>   exit 0 when nothing is found
#   scan-personal.sh --list         print the files that would be searched
# The terms file lies outside the checkout, one term per line. The output
# names only a file and a count, never a term.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"

list_files() {
  git ls-files --cached --others --exclude-standard -- \
    Package.swift Sources Tests Resources Fixtures scripts README.md | sort -u
  if [ -d build/LinkFork.app ]; then
    find build/LinkFork.app -type f | sort
  fi
}

if [ "${1:-}" = "--list" ]; then
  list_files
  exit 0
fi

if [ "$#" -ne 1 ]; then
  echo "scan-personal.sh: usage: scan-personal.sh <terms file> | --list" >&2
  exit 2
fi
terms="$1"
if [ ! -f "$terms" ] || [ ! -r "$terms" ]; then
  echo "scan-personal.sh: the terms file is missing or not readable" >&2
  exit 2
fi
terms_dir="$(cd "$(dirname "$terms")" && pwd -P)"
terms_abs="$terms_dir/$(basename "$terms")"
case "$terms_abs" in
  "$root"/*)
    echo "scan-personal.sh: the terms file must lie outside the checkout" >&2
    exit 2
    ;;
esac

# The home-folder prefix is built from parts so this script never holds it.
u='/Use'
prefix="${u}rs/"

failed=0
while IFS= read -r f; do
  [ -f "$f" ] || continue
  count=0
  n="$(grep -a -c -F -- "$prefix" "$f" || true)"
  count=$((count + n))
  while IFS= read -r term || [ -n "$term" ]; do
    term="${term%$'\r'}"
    [ -n "$term" ] || continue
    n="$(grep -a -i -w -F -c -e "$term" "$f" || true)"
    count=$((count + n))
  done < "$terms"
  if [ "$count" -gt 0 ]; then
    echo "$f: $count"
    failed=1
  fi
done < <(list_files)

if [ "$failed" -ne 0 ]; then
  echo "scan-personal.sh: personal data found in the files above" >&2
  exit 1
fi
echo "scan-personal.sh: no hits"
