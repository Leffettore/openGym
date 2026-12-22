#!/bin/sh
# Pulls new commits from the original repository (DuarteSantos8/openGym) into this checkout,
# pushes the result to origin (your fork)
# and rebuilds when something changed: docker compose if there is docker, else the systemd user
# services opengym-api and opengym-web (put node on PATH in the cron line). Nightly at 4:
#   0 4 * * * /path/to/openGym/scripts/sync-upstream.sh >> /path/to/openGym/sync-upstream.log 2>&1
# A merge conflict aborts the merge and exits non-zero; nothing is rebuilt.
set -eu

UPSTREAM_URL=${UPSTREAM_URL:-https://github.com/DuarteSantos8/openGym.git}
BRANCH=${BRANCH:-main}

cd "$(dirname "$0")/.."
exec 9>.git/sync-upstream.lock
flock -n 9 || { echo "sync-upstream: already running"; exit 0; }

git remote get-url upstream >/dev/null 2>&1 || git remote add upstream "$UPSTREAM_URL"
git fetch --quiet upstream "$BRANCH"

before=$(git rev-parse HEAD)
# The fork first, so what was pushed there is built too and the push below stays a fast-forward.
git fetch --quiet origin "$BRANCH"
for ref in "origin/$BRANCH" "upstream/$BRANCH"; do
  git merge --no-edit "$ref" || { git merge --abort; echo "sync-upstream: conflict with $ref, merge aborted"; exit 1; }
done
# A failed push does not hold back the rebuild; it is tried again on the next run.
GIT_TERMINAL_PROMPT=0 git push --quiet origin "HEAD:$BRANCH" || echo "sync-upstream: push to origin failed"
head=$(git rev-parse HEAD)
# The last commit that was built, so a failed build is retried the next night.
[ "$(cat .git/sync-built 2>/dev/null)" = "$head" ] && { echo "$(date -Is) up to date"; exit 0; }

echo "$(date -Is) updated $before -> $head, rebuilding"
if command -v docker >/dev/null 2>&1; then
  docker compose up -d --build
else
  (cd api && npm ci --omit=dev --no-audit --no-fund)
  (cd frontend && npm ci --no-audit --no-fund && npm run build)
  XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)} systemctl --user restart opengym-api opengym-web
fi
echo "$head" > .git/sync-built
echo "$(date -Is) done"
