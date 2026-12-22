#!/usr/bin/env bash
# scripts/local-gate.sh: the checks of .github/workflows/tests.yml, run on our own host in pinned containers
# (no host PHP, no host Node). One PASS/FAIL line per stage; the exit code is the number of failed stages, capped at
# 125 (0 only when no stage failed; bash would wrap 256 to 0).
#
#   scripts/local-gate.sh [--src DIR] [--php "8.5 8.4"] [--only STAGE[,STAGE...]] [--keep]
#   scripts/local-gate.sh --parity [WORKFLOW]   compare .github/workflows/tests.yml with what this script runs; exit 1
#                                               on any drift (a run: step, the matrix, the extensions or node version)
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
# Parity with tests.yml is checked, not asserted: --parity reads the workflow and fails on any run: step this script
# does not run, a matrix or extension list other than PHP_IMAGE's keys and EXTENSIONS, or a node-version other than
# NODE_IMAGE's (local-gate-red.sh runs it, plus a drifted copy that must fail). Differences, on purpose: the two audits run once (they read only the
# lock files, which are the same for every leg); the keypair goes to a fresh per-run dir (.gate-jwt) instead of
# config/jwt; tests run with --network none; every stage runs and reports even after an audit fails (the workflow
# stops its leg at the first red step).
# Trust: composer install runs the repository's own scripts and plugins WITH network access, as the workflow does.
# Gate trusted code only; this is not a sandbox for hostile code. --src copies leave out local secrets and keys:
# .env.local, .env.*.local, config/jwt, auth.json, .npmrc and config/secrets/*/*.decrypt.private.php (and the setup
# fails if any of them is still in the copy); --keep leaves the work dir, the generated JWT keys included, on disk.
# Fail closed: --only must be a comma list of known stages (no empty item, no spaces); --php must name at least one
# version, each pinned below, none twice; any setup step that does not work is a failure; a stage that cannot run
# because something before it failed is reported FAIL (skipped) and counted.
set -uo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
src="" phps="8.5 8.4" only="" only_set=0 keep=0 parity=""
while [ $# -gt 0 ]; do
  case "$1" in
    --parity) parity=${2:-$here/.github/workflows/tests.yml}; break ;;
    --src) src=${2:?--src needs a dir}; shift 2 ;;
    --php) phps=${2?--php needs versions}; shift 2 ;;
    --only) only=${2?--only needs stages}; only_set=1; shift 2 ;;
    --keep) keep=1; shift ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "local-gate: unknown argument: $1" >&2; exit 64 ;;
  esac
done
STAGES="composer-install jwt unit api scenario composer-audit npm-audit"
# Pinned images (tag for reading, digest for the pull). Bump both together.
declare -A PHP_IMAGE=(
  [8.5]="php:8.5-cli-bookworm@sha256:a46a30aa1caf32c10565e24aba8c311842c48befea929bfe8881f4aaa6dd056d"
  [8.4]="php:8.4-cli-bookworm@sha256:eec8e51a94704052a2f2bee0eac0338b2b7c232428c0a6cc5f7d3374165de4bf"
)
COMPOSER_IMAGE="composer:2@sha256:d301f89c4b4af25be5c735b80cac42e3caaa06c638006b10fa81ab39c4d92646"
NODE_IMAGE="node:22-bookworm-slim@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e"
EXTENSIONS="intl, pdo_sqlite, gd"
# The workflow's run: steps this script runs (one per line, exactly as written there).
RUN_STEPS="composer audit --locked
npm audit --package-lock-only
php bin/console lexik:jwt:generate-keypair --no-interaction
php bin/phpunit --testsuite Unit
php bin/phpunit --testsuite Api
php bin/phpunit --testsuite Scenario"

if [ -n "$parity" ]; then
  [ -f "$parity" ] || { echo "local-gate --parity: no such workflow: $parity" >&2; exit 66; }
  drift=0
  got=$(sed -n 's/^ *run: *//p' "$parity" | sort); want_steps=$(printf '%s\n' "$RUN_STEPS" | sort)
  [ "$got" = "$want_steps" ] || { drift=1; echo "parity: run: steps differ (workflow < > this script):"; diff <(printf '%s\n' "$got") <(printf '%s\n' "$want_steps"); }
  m=$(sed -n "s/^ *php: *\[\(.*\)\] *$/\1/p" "$parity" | tr -d "' " | tr ',' '\n' | sort | paste -sd' ')
  k=$(printf '%s\n' "${!PHP_IMAGE[@]}" | sort | paste -sd' ')
  [ -n "$m" ] && [ "$m" = "$k" ] || { drift=1; echo "parity: matrix php '$m' vs pinned '$k'"; }
  e=$(sed -n 's/^ *extensions: *//p' "$parity")
  [ "$e" = "$EXTENSIONS" ] || { drift=1; echo "parity: extensions '$e' vs '$EXTENSIONS'"; }
  n=$(sed -n "s/^ *node-version: *[\"']\{0,1\}\([0-9]*\)[\"']\{0,1\} *$/\1/p" "$parity")
  [ -n "$n" ] && [ "node:$n-" = "${NODE_IMAGE%%bookworm*}" ] || { drift=1; echo "parity: node-version '$n' vs $NODE_IMAGE"; }
  grep -q 'ramsey/composer-install@' "$parity" || { drift=1; echo "parity: the composer install step is not ramsey/composer-install"; }
  [ "$drift" = 0 ] && echo "parity: ok ($parity)" || echo "parity: DRIFT"
  exit "$drift"
fi

command -v docker >/dev/null || { echo "local-gate: docker not found" >&2; exit 69; }
ONLY=()
if [ "$only_set" = 1 ]; then
  [[ "$only" =~ ^[a-z-]+(,[a-z-]+)*$ ]] || { echo "local-gate: --only must be STAGE[,STAGE...] with no empty item or space: '$only'" >&2; exit 64; }
  IFS=, read -ra ONLY <<<"$only"
  for s in "${ONLY[@]}"; do
    case " $STAGES " in *" $s "*) ;; *) echo "local-gate: unknown stage in --only: '$s' (known: $STAGES)" >&2; exit 64 ;; esac
  done
fi
read -ra PHPS <<<"$phps"
[ "${#PHPS[@]}" -gt 0 ] || { echo "local-gate: --php is empty: nothing would run" >&2; exit 64; }
declare -A seen_php=()
for v in "${PHPS[@]}"; do
  [ -n "${PHP_IMAGE[$v]:-}" ] || { echo "local-gate: no pinned image for PHP '$v' (pinned: ${!PHP_IMAGE[*]})" >&2; exit 64; }
  [ -z "${seen_php[$v]:-}" ] || { echo "local-gate: PHP $v named twice" >&2; exit 64; }
  seen_php[$v]=1
done
setup_fail() { echo "FAIL setup ($1)"; echo "local-gate: setup did not work; no stage ran"; exit 1; }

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
    --exclude=./.env.local --exclude='./.env.*.local' --exclude=./config/jwt --exclude=./auth.json --exclude=./.npmrc \
    --exclude='./config/secrets/*/*.decrypt.private.php' -cf - . | tar -C "$work/src" -xf - \
    || setup_fail "copy of $src"
  left=$(cd "$work/src" && ls -d .env.local .env.*.local config/jwt auth.json .npmrc config/secrets/*/*.decrypt.private.php 2>/dev/null)
  [ -z "$left" ] || setup_fail "local secrets still in the copy: $(echo $left)"
else
  git -C "$here" archive HEAD | tar -C "$work/src" -xf - || setup_fail "git archive HEAD"
fi
[ -f "$work/src/composer.json" ] || setup_fail "the tree under test has no composer.json"

want() {  # want STAGE-NAME (without @V): is it selected? (exact match against the validated --only list)
  [ "$only_set" = 0 ] && return 0
  local s; for s in "${ONLY[@]}"; do [ "$s" = "$1" ] && return 0; done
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
for v in "${PHPS[@]}"; do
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
[ "$fails" -eq 0 ] && exit 0
exit $(( fails > 125 ? 125 : fails ))
