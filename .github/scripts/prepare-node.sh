#!/usr/bin/env bash
# Creates the Node.js source tree for iOS: the official nodejs/node tag plus the patches and files
# of the nodejs-mobile recipe. Unlike the recipe's own scripts/prepare.sh, it can use a newer
# Node.js release than the one that the recipe was made for.
#
# Usage: prepare-node.sh <recipe checkout> <Node.js version> <expected git tree hash> <output directory>
set -euo pipefail

RECIPE=$(cd "$1" && pwd)
VERSION=$2
EXPECTED_TREE=$3
mkdir "$4"
cd "$4"

BASE=$(grep -Ev '^\s*(#|$)' "$RECIPE/upstream-base.txt" | head -n1)
git init -q .
git config user.name "nodejs-mobile"
git config user.email "nodejs-mobile@invalid"
# The three-way merge of the patches needs the files of the release they were made for.
for tag in "$BASE" "v$VERSION"; do
  git fetch -q --depth 1 https://github.com/nodejs/node.git "refs/tags/$tag:refs/tags/$tag"
done
git -c advice.detachedHead=false checkout -q "v$VERSION"

while IFS= read -r patch || [ -n "$patch" ]; do
  case "$patch" in
    "" | \#*) continue ;;
    # Only change upstream's tests, documentation and CI, which are not part of the framework.
    test-skip-adapt-* | doc-* | ci-*) continue ;;
  esac
  git am --quiet --3way --keep-cr --whitespace=nowarn "$RECIPE/patches/$patch"
done < "$RECIPE/patches/series"

FILES=$(mktemp)
git -C "$RECIPE/mobile-src" ls-files -z . > "$FILES"
git -C "$RECIPE" archive HEAD:mobile-src | tar -xf -

# Shown as process.versions.mobile
IFS=. read -r major minor patch <<< "$VERSION"
sed -i.bak -E \
  -e "s/(NODE_MOBILE_MAJOR_VERSION) [0-9]+/\1 $major/" \
  -e "s/(NODE_MOBILE_MINOR_VERSION) [0-9]+/\1 $minor/" \
  -e "s/(NODE_MOBILE_PATCH_VERSION) [0-9]+/\1 $patch/" \
  src/node_mobile_version.h
rm src/node_mobile_version.h.bak

git add -f --pathspec-from-file="$FILES" --pathspec-file-nul
git commit -q -m "nodejs-mobile files"

TREE=$(git rev-parse 'HEAD^{tree}')
if [ "$TREE" != "$EXPECTED_TREE" ]; then
  echo "The source tree is $TREE instead of $EXPECTED_TREE." >&2
  echo "Review the changes and then update the expected hash." >&2
  exit 1
fi
echo "Node.js $VERSION for iOS, tree $TREE"
