#!/bin/bash
# Decides whether the tested image is a new release. Input: packages.new (sorted "name version" lines:
# Alpine packages, the Go version and the Go modules in the binary).
# - tag v$(VERSION) missing                       → release VERSION as is (first release, or set by hand)
# - packages or Dockerfile changed since that tag → next YYYY.M.N (N counts the month's releases from 0), release
# - first run in a new month                      → YYYY.M.0 even without changes: the tag shows the image was
#                                                   rebuilt and tested this month
# - else                                          → nothing (no version= output)
# Release = commit VERSION + packages.txt, tag, release-notes.md for the GitHub Release.
set -euo pipefail
V=$(cat VERSION)
if git rev-parse -q --verify "refs/tags/v$V" >/dev/null; then
  MONTH=$(date -u +%Y.%-m)                       # Home Assistant style: 2026.12.0, 2026.12.1, 2027.1.0
  if [ "${V%.*}" = "$MONTH" ] && cmp -s packages.new packages.txt && git diff --quiet "v$V" HEAD -- Dockerfile; then
    echo "No change since v$V: nothing to release"; rm -f packages.new; exit 0
  fi
  if [ "${V%.*}" = "$MONTH" ]; then V="$MONTH.$(( ${V##*.} + 1 ))"; else V="$MONTH.0"; fi
  echo "$V" > VERSION
fi
touch packages.txt
split() { sort -k1,1 "$1"; }   # already "name version"
{
  echo "Upstream: ldez/traefik-certs-dumper \`$(sed -n 's/^ARG UPSTREAM_VERSION=//p' Dockerfile)\`, $(grep -m1 '^go ' packages.new), Alpine $(sed -n 's/^FROM alpine:\([^@]*\).*/\1/p' Dockerfile)"
  if [ -s packages.txt ]; then
    CHANGES=$(join -a2 -e '(new)' -o 0,1.2,2.2 <(split packages.txt) <(split packages.new) \
      | awk '$2 != $3 {print "- " $1 " " $2 " → " $3}')
    echo; echo "## Updated packages"
    echo "${CHANGES:-None (monthly release)}"
  fi
} > release-notes.md
mv packages.new packages.txt
git add VERSION packages.txt
git diff --cached --quiet || git commit -q -m "release: v$V"   # VERSION set by hand + same packages: tag as is
git tag "v$V"
echo "Releasing v$V"; cat release-notes.md
echo "version=$V" >> "${GITHUB_OUTPUT:-/dev/null}"
