#!/bin/bash
# Uploads the flat package directory $1 to the "binhost" release. The index goes up after the packages
# and before old ones are deleted, so an install running meanwhile always finds what the index lists.
set -euo pipefail
cd "$1"
gh release view binhost --json assets --jq '.assets[] | "\(.name) \(.size)"' | sort >/tmp/old
stat -c '%n %s' ./* | sed 's|^\./||' | sort >/tmp/new
comm -13 /tmp/old /tmp/new | cut -d' ' -f1 | sed -n '/[.]gpkg[.]tar$/p' | xargs -r -n 10 gh release upload binhost --clobber
gh release upload binhost --clobber repos.tar.gz Packages
comm -23 <(cut -d' ' -f1 /tmp/old) <(cut -d' ' -f1 /tmp/new) | xargs -r -n1 gh release delete-asset binhost --yes
