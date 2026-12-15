#!/usr/bin/env bash
# Makes a release of this fork: runs the tests, tags the current commit with
# the next date-based version, pushes master and the tag, waits for the GitHub
# Actions build (Docker image + GitHub release), and optionally closes issues.
#
# Usage: local/release.sh [--close 5,8,10] [vYYYY.M.N]
#
# Without a version, the next one is worked out from the latest v20* tag:
# v2026.12.0 -> v2026.12.1, and in a new month v2027.1.0. Only v20* tags count
# (upstream's v0.1.x tags are ignored).
#
# Run it from the master branch with everything committed. Afterwards, update
# the running server with local/deploy-mac.sh (or pull the new image on the Pi).
set -euo pipefail

cd "$(dirname "$0")/.."
close=""
tag=""
while [ $# -gt 0 ]; do
  case "$1" in
    --close) close=$2; shift 2 ;;
    v20*) tag=$1; shift ;;
    *) echo "Usage: $0 [--close 5,8,10] [vYYYY.M.N]" >&2; exit 1 ;;
  esac
done

[ "$(git branch --show-current)" = master ] || { echo "Switch to master first." >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit or stash your changes first." >&2; exit 1; }
git fetch -q origin master
git merge-base --is-ancestor origin/master HEAD || { echo "master is behind or diverged from origin/master." >&2; exit 1; }

if [ -z "$tag" ]; then
  year=$(date +%Y); month=$((10#$(date +%m)))
  latest=$(git tag -l 'v20*' --sort=-v:refname | head -n1)
  if [[ "$latest" =~ ^v${year}\.${month}\.([0-9]+)$ ]]; then
    tag="v${year}.${month}.$((BASH_REMATCH[1] + 1))"
  else
    tag="v${year}.${month}.0"
  fi
fi
git rev-parse -q --verify "refs/tags/$tag" >/dev/null && { echo "$tag already exists." >&2; exit 1; }

echo "== Releasing $tag ($(git rev-parse --short HEAD))"
echo "== Tests"
if test_output=$(env MIX_ENV=test mix test 2>&1); then
  echo "$test_output" | grep -E "^Result"
else
  echo "$test_output" | grep -E "^Result|^\s+[0-9]+\) test"
  echo "Tests failed; not releasing." >&2
  exit 1
fi

echo "== Tag and push"
git tag -a "$tag" -m "$tag"
git push origin master
git push origin "$tag"

# The repository we push to (origin). Not `gh repo view`: for a fork, gh answers with the upstream project.
repo=$(git remote get-url origin | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')
case "$repo" in */*) ;; *) echo "Could not work out the GitHub repository from the origin remote." >&2; exit 1 ;; esac
echo "== Waiting for the build"
run=""
for _ in $(seq 1 90); do
  run=$(gh run list -R "$repo" --branch "$tag" --limit 1 --json databaseId --jq '.[0].databaseId // empty')
  [ -n "$run" ] && break
  sleep 2
done
[ -n "$run" ] || { echo "No build started for $tag; check the Actions tab." >&2; exit 1; }
gh run watch "$run" -R "$repo" --exit-status --interval 20 >/dev/null 2>&1 || true
gh run view "$run" -R "$repo" --json conclusion,jobs --jq '"run: \(.conclusion)", (.jobs[] | "  \(.name): \(.conclusion)")'
conclusion=$(gh run view "$run" -R "$repo" --json conclusion --jq .conclusion)
[ "$conclusion" = success ] || { echo "The build did not succeed; see https://github.com/$repo/actions/runs/$run" >&2; exit 1; }

echo "== Release: https://github.com/$repo/releases/tag/$tag"
if [ -n "$close" ]; then
  for n in ${close//,/ }; do
    gh issue close "$n" -R "$repo" -c "Released in [$tag](https://github.com/$repo/releases/tag/$tag)." >/dev/null && echo "closed #$n"
  done
fi
