#!/usr/bin/env bash
# scripts/local-gate.sh: the checks of .github/workflows/tests.yml, run on our own host in pinned containers
# (no host PHP, no host Node). One PASS/FAIL line per stage; the exit code is the number of failed stages.
#
#   scripts/local-gate.sh [--src DIR] [--php "8.5 8.4"] [--only STAGE[,STAGE...]] [--keep]
#
# Stages, per PHP version V (the workflow's matrix is 8.4 and 8.5):
#   composer-install@V   composer install, APP_ENV=test (needs the network)
#   jwt@V                lexik:jwt:generate-keypair into a fresh temp dir (JWT_SECRET_KEY/JWT_PUBLIC_KEY point there)
#   unit@V api@V scenario@V   bin/phpunit --testsuite Unit|Api|Scenario, run with --network none
# and once:
#   composer-audit       composer audit --locked
#   npm-audit            npm audit --package-lock-only
# A stage whose prerequisite failed is reported FAIL (skipped) and counts as failed.
#
# --src DIR tests a copy of DIR (never DIR itself); the default is `git archive HEAD` of this repo, so the gate
# sees committed state only. --only runs just the named stages (their prerequisites run too). --keep leaves the
# work dir in place and prints its path. LOCAL_GATE_TMP sets where work dirs go (default ~/.cache/car-coop-gate).
# The dependency-review job of the workflow is a GitHub service and has no local equivalent; it is not run here.
# Parity with tests.yml (read 2026-12-22): same matrix (8.4, 8.5), same extensions (intl, pdo_sqlite, gd), APP_ENV=test
# for install and keypair, the same three suites. Differences, on purpose: the two audits run once (they read only the
# lock files, which are the same for every leg); the keypair goes to a fresh per-run dir (.gate-jwt) instead of
# config/jwt; tests run with --network none.
# Trust: composer install runs the repository's own scripts and plugins WITH network access, as the workflow does.
# Gate trusted code only; this is not a sandbox for hostile code. --src copies leave out .env.local, .env.*.local and
# config/jwt (local secrets and keys), and --keep leaves the work dir, the generated JWT keys included, on disk.
# Fail closed: an unknown --only stage, an empty --php list, or any setup step that does not work is a failure; a
# stage that cannot run because something before it failed is reported FAIL (skipped) and counted.
set -uo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
src="" phps="8.5 8.4" only="" keep=0
while [ $# -gt 0 ]; do
  case "$1" in
    --src) src=${2:?--src needs a dir}; shift 2 ;;
    --php) phps=${2?--php needs versions}; shift 2 ;;
    --only) only=${2:?--only needs stages}; shift 2 ;;
    --keep) keep=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "local-gate: unknown argument: $1" >&2; exit 64 ;;
  esac
done
command -v docker >/dev/null || { echo "local-gate: docker not found" >&2; exit 69; }
STAGES="composer-install jwt unit api scenario composer-audit npm-audit"
for s in ${only//,/ }; do
  case " $STAGES " in *" $s "*) ;; *) echo "local-gate: unknown stage in --only: '$s' (known: $STAGES)" >&2; exit 64 ;; esac
done
[ -n "${phps// /}" ] || { echo "local-gate: --php is empty: nothing would run" >&2; exit 64; }
setup_fail() { echo "FAIL setup ($1)"; echo "local-gate: setup did not work; no stage ran"; exit 1; }

# Pinned images (tag for reading, digest for the pull). Bump both together.
declare -A PHP_IMAGE=(
  [8.5]="php:8.5-cli-bookworm@sha256:a46a30aa1caf32c10565e24aba8c311842c48befea929bfe8881f4aaa6dd056d"
  [8.4]="php:8.4-cli-bookworm@sha256:eec8e51a94704052a2f2bee0eac0338b2b7c232428c0a6cc5f7d3374165de4bf"
)
COMPOSER_IMAGE="composer:2@sha256:d301f89c4b4af25be5c735b80cac42e3caaa06c638006b10fa81ab39c4d92646"
NODE_IMAGE="node:22-bookworm-slim@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e"

tmproot=${LOCAL_GATE_TMP:-$HOME/.cache/car-coop-gate}
mkdir -p "$tmproot" || setup_fail "cannot create $tmproot"
work=$(mktemp -d "$tmproot/run.XXXXXX") || setup_fail "mktemp in $tmproot"
cleanup() { if [ "$keep" = 1 ]; then echo "local-gate: work dir kept: $work"; else rm -rf "$work"; fi; }
trap cleanup EXIT

# The tree under test, as a plain copy.
mkdir "$work/src" || setup_fail "mkdir $work/src"
if [ -n "$src" ]; then
  [ -d "$src" ] || { echo "local-gate: no such dir: $src" >&2; exit 66; }
  tar -C "$src" --exclude=./vendor --exclude=./node_modules --exclude=./var --exclude=./.git \
    --exclude=./.env.local --exclude='./.env.*.local' --exclude=./config/jwt -cf - . | tar -C "$work/src" -xf - \
    || setup_fail "copy of $src"
else
  git -C "$here" archive HEAD | tar -C "$work/src" -xf - || setup_fail "git archive HEAD"
fi
[ -f "$work/src/composer.json" ] || setup_fail "the tree under test has no composer.json"

want() {  # want STAGE-NAME (without @V): is it selected?
  [ -z "$only" ] && return 0
  case ",$only," in *",$1,"*) return 0 ;; esac
  return 1
}

fails=0
report() {  # report STAGE RC LOG
  if [ "$2" = 0 ]; then echo "PASS $1"; else echo "FAIL $1 (rc $2; log $3)"; fails=$((fails + 1)); fi
}
skip() { echo "FAIL $1 (skipped: $2)"; fails=$((fails + 1)); }
logs="$work/logs"; mkdir "$logs" || setup_fail "mkdir $logs"
[ "$keep" = 1 ] || logs_note=" (use --keep to keep logs)"

uidgid="$(id -u):$(id -g)"
run() {  # run IMAGE NETWORK DIR ENV... -- CMD...
  local image=$1 net=$2 dir=$3; shift 3
  local envs=()
  while [ "$1" != -- ]; do envs+=(-e "$1"); shift; done; shift
  docker run --rm --network "$net" -u "$uidgid" -e HOME=/tmp -e COMPOSER_HOME=/tmp/composer \
    -v "$dir:/app" -w /app "${envs[@]}" "$image" "$@"
}

# One gate image per PHP version: the pinned base plus the workflow's extensions (intl, pdo_sqlite, gd) and
# the pinned composer binary. Tagged with this script's own name, so it never shares a tag with a live image.
gate_image() {  # gate_image V -> prints the tag, builds it if missing
  local v=$1 base=${PHP_IMAGE[$1]} tag
  tag="car-coop-local-gate:php$v-$(printf '%s %s' "$base" "$COMPOSER_IMAGE" | sha256sum | cut -c1-12)"
  if ! docker image inspect "$tag" >/dev/null 2>&1; then
    docker build -q -t "$tag" - >"$logs/image-$v.log" 2>&1 <<EOF || return 1
FROM $COMPOSER_IMAGE AS composer
FROM $base
RUN apt-get update && apt-get install -y --no-install-recommends git unzip libicu-dev libpng-dev libzip-dev \\
 && docker-php-ext-install intl gd zip && rm -rf /var/lib/apt/lists/*
RUN php -m | grep -qx pdo_sqlite
COPY --from=composer /usr/bin/composer /usr/bin/composer
EOF
  fi
  echo "$tag"
}

audited=0   # composer-audit runs once, with the first PHP leg whose install worked
for v in $phps; do
  [ -n "${PHP_IMAGE[$v]:-}" ] || { skip "php$v" "no pinned image for PHP $v"; continue; }
  need=0
  for s in composer-install jwt unit api scenario; do want "$s" && need=1; done
  [ "$audited" = 0 ] && want composer-audit && need=1
  [ "$need" = 1 ] || continue

  # a leg that cannot be set up fails every stage it would have run (each one counted)
  legfail() {
    local s; for s in composer-install jwt unit api scenario; do want "$s" && skip "$s@$v" "$1"; done
  }
  img=$(gate_image "$v") || { legfail "image build failed, log $logs/image-$v.log"; continue; }
  tree="$work/php$v"
  { cp -a "$work/src" "$tree" && mkdir "$tree/.gate-jwt"; } || { legfail "could not copy the tree for PHP $v"; continue; }
  jenv=(APP_ENV=test JWT_SECRET_KEY=/app/.gate-jwt/private.pem JWT_PUBLIC_KEY=/app/.gate-jwt/public.pem)

  run "$img" bridge "$tree" APP_ENV=test -- composer install --no-interaction --no-progress >"$logs/install-$v.log" 2>&1
  irc=$?; report "composer-install@$v" "$irc" "$logs/install-$v.log"

  if [ "$audited" = 0 ] && [ "$irc" = 0 ] && want composer-audit; then
    run "$img" bridge "$tree" -- composer audit --locked >"$logs/composer-audit.log" 2>&1
    report composer-audit $? "$logs/composer-audit.log"; audited=1
  fi

  jrc=1
  if [ "$irc" = 0 ]; then
    if want jwt || want unit || want api || want scenario; then
      run "$img" none "$tree" "${jenv[@]}" -- php bin/console lexik:jwt:generate-keypair --no-interaction >"$logs/jwt-$v.log" 2>&1
      jrc=$?
      [ "$jrc" = 0 ] && { [ -s "$tree/.gate-jwt/private.pem" ] && [ -s "$tree/.gate-jwt/public.pem" ] || jrc=2; }
      report "jwt@$v" "$jrc" "$logs/jwt-$v.log"
    fi
  else
    want jwt && skip "jwt@$v" "composer-install@$v failed"
  fi

  for suite in Unit Api Scenario; do
    s=$(echo "$suite" | tr '[:upper:]' '[:lower:]')
    want "$s" || continue
    if [ "$jrc" != 0 ]; then skip "$s@$v" "composer-install or jwt failed"; continue; fi
    run "$img" none "$tree" "${jenv[@]}" -- php bin/phpunit --testsuite "$suite" >"$logs/$s-$v.log" 2>&1
    report "$s@$v" $? "$logs/$s-$v.log"
  done
done

[ "$audited" = 0 ] && want composer-audit && skip composer-audit "no PHP leg installed its dependencies"

if want npm-audit; then
  if mkdir "$work/npm" && cp "$work/src/package.json" "$work/src/package-lock.json" "$work/npm/"; then
    run "$NODE_IMAGE" bridge "$work/npm" -- npm audit --package-lock-only >"$logs/npm-audit.log" 2>&1
    report npm-audit $? "$logs/npm-audit.log"
  else
    skip npm-audit "package.json or package-lock.json missing from the tree"
  fi
fi

echo "local-gate: $fails failed stage(s)${logs_note:-}"
exit "$fails"
