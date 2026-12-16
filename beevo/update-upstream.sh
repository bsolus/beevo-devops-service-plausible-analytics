#!/usr/bin/env bash
# Updates this fork to a Plausible release while keeping Beevo's changes.
#
#   beevo/update-upstream.sh            latest stable release
#   beevo/update-upstream.sh v3.3.0     a specific release
#
# Our changes (current branch vs. the release in beevo/UPSTREAM_VERSION) are
# re-applied on top of the new release, so only files we changed can conflict.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

UPSTREAM_URL=https://github.com/plausible/analytics.git
# Own namespace: upstream tags must never be pushed to origin by accident,
# since `v*` tags trigger Plausible's image publishing workflow.
REFS=refs/plausible

die() { echo "error: $*" >&2; exit 1; }

[ -z "$(git status --porcelain --untracked-files=no)" ] || die "commit or stash your changes first"

current=$(cat beevo/UPSTREAM_VERSION)
target=${1:-$(git ls-remote --tags --refs "$UPSTREAM_URL" 'v*' |
  sed 's|.*refs/tags/||' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -t. -k1.2,1n -k2,2n -k3,3n | tail -1)}
[ -n "$target" ] || die "could not find the latest release"

if [ "$current" = "$target" ]; then
  echo "Already on $current"
  exit 0
fi

branch="update/plausible-$target"
git show-ref --verify --quiet "refs/heads/$branch" && die "branch $branch already exists"

echo "Updating $current -> $target"
git fetch --no-tags "$UPSTREAM_URL" \
  "+refs/tags/$current:$REFS/$current" "+refs/tags/$target:$REFS/$target"

status=0
result=$(git merge-tree --write-tree --name-only --messages \
  --merge-base="$REFS/$current^{commit}" HEAD "$REFS/$target^{commit}") || status=$?
[ "$status" -le 1 ] || die "git merge-tree failed: $result"
tree=$(head -1 <<<"$result")

git switch -c "$branch"
git merge --no-commit --no-ff -s ours "$REFS/$target^{commit}" >/dev/null
git read-tree --reset -u "$tree"
echo "$target" > beevo/UPSTREAM_VERSION
git add beevo/UPSTREAM_VERSION

if [ "$status" -eq 1 ]; then
  echo
  echo "Conflicts to resolve (look for <<<<<<< markers):"
  tail -n +2 <<<"$result"
  echo
  echo "Then: git add -A && git commit -m 'Update Plausible to $target'"
  exit 1
fi

git commit -q -m "Update Plausible to $target"
echo
echo "Done, on branch $branch. Our changes on top of $target:"
git diff --stat "$REFS/$target^{commit}" HEAD
echo
echo "Before merging: read the release notes and run the contract tests"
echo "  https://github.com/plausible/analytics/releases"
echo "  MIX_ENV=ce_test mix test test/beevo"
