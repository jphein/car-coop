#!/usr/bin/env bash
# scripts/local-gate.sh: the checks of .github/workflows/tests.yml, run on our own host in pinned containers
# (no host PHP, no host Node). One PASS/FAIL line per stage; the exit code is the number of failed stages, capped at
# 125 (0 only when no stage failed; bash would wrap 256 to 0).
#
#   scripts/local-gate.sh [--src DIR] [--php "8.5 8.4"] [--only STAGE[,STAGE...]] [--keep]
#   scripts/local-gate.sh --parity [WORKFLOW]   compare .github/workflows/tests.yml, read as YAML, with what this
#                                               script mirrors; exit 1 on any drift (a step, a condition, an env, an
#                                               input, a job), 69 when python3-yaml is missing; takes no other option
#
# Stages, per PHP version V (the workflow's matrix is 8.4 and 8.5):
#   composer-install@V   composer install, APP_ENV=test (needs the network)
#   jwt@V                lexik:jwt:generate-keypair into a fresh temp dir (JWT_SECRET_KEY/JWT_PUBLIC_KEY point there)
#   unit@V api@V scenario@V   bin/phpunit --testsuite Unit|Api|Scenario --fail-on-empty-test-suite, --network none
# and once:
#   composer-audit       composer audit --locked
#   npm-audit            npm audit --package-lock-only
# A stage whose prerequisite failed is reported FAIL (skipped) and counts as failed.
#
# --src DIR tests a copy of DIR (never DIR itself); the default is `git archive HEAD` of this repo, so the gate
# sees committed state only. --only runs just the named stages (their prerequisites run too). --keep leaves the
# work dir in place and prints its path. LOCAL_GATE_TMP sets where work dirs go (default ~/.cache/car-coop-gate).
# The dependency-review job of the workflow is a GitHub service and has no local equivalent; it is not run here.
# Parity with tests.yml is checked, not asserted: --parity parses the workflow (python3-yaml, read as YAML 1.2 does:
# only true/false are booleans, a repeated key is an error) and fails when any job
# or step differs from WORKFLOW_CANON below, when its phpunit run: steps differ from RUN_STEPS, or when the matrix,
# extensions or node-version differ from PHP_IMAGE's keys, EXTENSIONS and NODE_IMAGE (local-gate-red.sh runs it, plus
# two valid drifted copies that must fail). Differences, on purpose: the two audits run once (they read only the
# lock files, which are the same for every leg); the keypair goes to a fresh per-run dir (.gate-jwt) instead of
# config/jwt; tests run with --network none and fail on an empty suite; every stage runs and reports even after an audit fails (the workflow
# stops its leg at the first red step).
# Trust: composer install runs the repository's own scripts and plugins WITH network access, as the workflow does.
# Gate trusted code only; this is not a sandbox for hostile code. Both copies (--src and git archive) leave out local
# secrets and keys at any depth: .env.local, .env.*.local, .env.local.php, config/jwt, auth.json, .npmrc and
# config/secrets/*/*.decrypt.private.php (and the setup fails if any of them is still in the copy); --keep leaves the work dir, the generated JWT keys included, on disk.
# Fail closed: --only must be a comma list of known stages (no empty item, no spaces); --php must be one line of
# X.Y versions, each pinned below, none twice; --src, --php and --only each at most once; --parity takes no other option; any setup step that does not work is a failure; a stage that cannot run
# because something before it failed is reported FAIL (skipped) and counted.
set -uo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
src="" src_set=0 phps="8.5 8.4" php_set=0 only="" only_set=0 keep=0 parity="" parity_set=0 exec_opt=""
twice() { echo "local-gate: $1 given twice (the second would silently replace the first)" >&2; exit 64; }   # xreview r5 on #22 f6
while [ $# -gt 0 ]; do
  case "$1" in
    --parity) parity_set=1; parity=$here/.github/workflows/tests.yml
              if [ $# -ge 2 ] && [ "${2#--}" = "$2" ]; then parity=$2; shift; fi; shift ;;
    --src) [ "$src_set" = 0 ] || twice --src; src=${2:?--src needs a dir}; src_set=1; exec_opt=$1; shift 2 ;;
    --php) [ "$php_set" = 0 ] || twice --php; phps=${2?--php needs versions}; php_set=1; exec_opt=$1; shift 2 ;;
    --only) [ "$only_set" = 0 ] || twice --only; only=${2?--only needs stages}; only_set=1; exec_opt=$1; shift 2 ;;
    --keep) keep=1; exec_opt=$1; shift ;;
    -h|--help) sed -n '2,37p' "$0"; exit 0 ;;
    *) echo "local-gate: unknown argument: $1" >&2; exit 64 ;;
  esac
done
# --parity runs nothing, so an execution option beside it would read as a green run of stages that never ran
[ "$parity_set" = 1 ] && [ -n "$exec_opt" ] && { echo "local-gate: --parity takes no other option ($exec_opt given)" >&2; exit 64; }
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

PARITY_PY=$(cat <<'PY'
import json, sys
try:
    import yaml
except Exception as e:
    print("parity: UNMEASURED (python3 yaml module missing: %s)" % e); sys.exit(69)
# GitHub Actions reads YAML 1.2: only true/false are booleans (on, yes, off stay strings), and a key may not repeat.
class Loader(yaml.SafeLoader):
    pass
Loader.yaml_implicit_resolvers = {c: [(t, r) for t, r in rs if t != "tag:yaml.org,2002:bool"]
                                  for c, rs in yaml.SafeLoader.yaml_implicit_resolvers.items()}
import re
Loader.add_implicit_resolver("tag:yaml.org,2002:bool", re.compile(r"^(?:true|True|TRUE|false|False|FALSE)$"), list("tTfF"))
def no_dupes(loader, node, deep=False):
    seen = set()
    for kn, _ in node.value:
        k = loader.construct_object(kn, deep=deep)
        if k in seen: raise yaml.constructor.ConstructorError(None, None, "duplicate key %r" % (k,), kn.start_mark)
        seen.add(k)
    return loader.construct_mapping(node, deep=deep)
Loader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, no_dupes)
mode, path = sys.argv[1], sys.argv[2]
try:
    with open(path) as f:
        doc = yaml.load(f, Loader=Loader)
except Exception as e:
    print("parity: the workflow does not parse as YAML: %s" % str(e).splitlines()[0]); sys.exit(1)
def keys(o):
    if isinstance(o, dict): return {str(k): keys(v) for k, v in o.items()}
    if isinstance(o, list): return [keys(v) for v in o]
    return o
doc = keys(doc)
if not isinstance(doc, dict) or not isinstance(doc.get("jobs"), dict):
    print("parity: the workflow has no jobs mapping"); sys.exit(1)
canon = []
top = {k: v for k, v in doc.items() if k not in ("jobs", "name")}
canon.append("top " + json.dumps(top, sort_keys=True))
runs, phps, ext, node = [], None, None, None
for jid, job in doc["jobs"].items():
    job = job if isinstance(job, dict) else {"?": job}
    canon.append("job %s %s" % (jid, json.dumps({k: v for k, v in job.items() if k not in ("steps", "name")}, sort_keys=True)))
    for i, st in enumerate(job.get("steps") or [], 1):
        st = st if isinstance(st, dict) else {"?": st}
        canon.append("job %s step %d %s" % (jid, i, json.dumps({k: v for k, v in st.items() if k != "name"}, sort_keys=True)))
        if jid == "phpunit":
            if "run" in st: runs.append(str(st["run"]))
            w = st.get("with") or {}
            if "extensions" in w: ext = str(w["extensions"])
            if "node-version" in w: node = str(w["node-version"])
    if jid == "phpunit":
        phps = ((job.get("strategy") or {}).get("matrix") or {}).get("php")
if mode == "emit":
    print("\n".join(canon)); sys.exit(0)
want_canon, want_runs, want_php, want_ext, want_node = [sys.argv[i] for i in range(3, 8)]
drift = 0
got, want = canon, want_canon.split("\n")
if got != want:
    drift = 1; print("parity: the workflow differs from what this gate mirrors (- workflow, + gate):")
    import difflib
    for l in difflib.unified_diff(got, want, "workflow", "gate", lineterm="", n=0):
        if not l.startswith(("---", "+++", "@@")): print("  " + l)
if sorted(runs) != sorted(want_runs.split("\n")):
    drift = 1; print("parity: phpunit run: steps %r vs this script's %r" % (runs, want_runs.split("\n")))
if sorted(str(p) for p in (phps or [])) != sorted(want_php.split()):
    drift = 1; print("parity: matrix php %r vs pinned %r" % (phps, want_php))
if ext != want_ext:
    drift = 1; print("parity: extensions %r vs %r" % (ext, want_ext))
if node != want_node:
    drift = 1; print("parity: node-version %r vs %r" % (node, want_node))
print("parity: ok (%s)" % path if drift == 0 else "parity: DRIFT")
sys.exit(drift)
PY
)
# What this gate mirrors: tests.yml read as YAML, one line per job and per step (names left out, keys sorted).
# Any other step, condition, env, input or job is drift; update this block and the script together.
WORKFLOW_CANON='top {"on": {"pull_request": null, "push": null}, "permissions": {"contents": "read"}}
job dependency-review {"if": "github.event_name == '\''pull_request'\''", "runs-on": "ubuntu-latest"}
job dependency-review step 1 {"uses": "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"}
job dependency-review step 2 {"uses": "actions/dependency-review-action@bbc44d14a204704ccc493733616cd1e93a0321ec", "with": {"fail-on-severity": "moderate"}}
job phpunit {"runs-on": "ubuntu-latest", "strategy": {"fail-fast": false, "matrix": {"php": ["8.4", "8.5"]}}}
job phpunit step 1 {"uses": "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"}
job phpunit step 2 {"uses": "shivammathur/setup-php@eb7c497e18156a6bbabfef1d3a82760b9eda3962", "with": {"coverage": "none", "extensions": "intl, pdo_sqlite, gd", "php-version": "${{ matrix.php }}"}}
job phpunit step 3 {"env": {"APP_ENV": "test"}, "uses": "ramsey/composer-install@65e4f84970763564f46a70b8a54b90d033b3bdda"}
job phpunit step 4 {"run": "composer audit --locked"}
job phpunit step 5 {"uses": "actions/setup-node@8fccf151e3ba8038c300f83b40c8fd1e94f9c5ce", "with": {"cache": "npm", "node-version": "22"}}
job phpunit step 6 {"run": "npm audit --package-lock-only"}
job phpunit step 7 {"env": {"APP_ENV": "test"}, "run": "php bin/console lexik:jwt:generate-keypair --no-interaction"}
job phpunit step 8 {"run": "php bin/phpunit --testsuite Unit"}
job phpunit step 9 {"run": "php bin/phpunit --testsuite Api"}
job phpunit step 10 {"run": "php bin/phpunit --testsuite Scenario"}'
if [ "$parity_set" = 1 ]; then
  [ -f "$parity" ] || { echo "local-gate --parity: no such workflow: $parity" >&2; exit 66; }
  command -v python3 >/dev/null || { echo "parity: UNMEASURED (python3 not found; YAML is read with python3-yaml)"; exit 69; }
  python3 -c "$PARITY_PY" check "$parity" "$WORKFLOW_CANON" "$RUN_STEPS" "${!PHP_IMAGE[*]}" "$EXTENSIONS" \
    "$(printf '%s' "${NODE_IMAGE#node:}" | cut -d- -f1)"
  exit $?
fi

ONLY=()
if [ "$only_set" = 1 ]; then
  [[ "$only" =~ ^[a-z-]+(,[a-z-]+)*$ ]] || { echo "local-gate: --only must be STAGE[,STAGE...] with no empty item or space: '$only'" >&2; exit 64; }
  IFS=, read -ra ONLY <<<"$only"
  for s in "${ONLY[@]}"; do
    case " $STAGES " in *" $s "*) ;; *) echo "local-gate: unknown stage in --only: '$s' (known: $STAGES)" >&2; exit 64 ;; esac
  done
fi
# one line of space-separated X.Y versions; anything else (a newline, a tab, a comma) is refused, never half-read
[[ "$phps" =~ ^[0-9]+\.[0-9]+(\ [0-9]+\.[0-9]+)*$ ]] || { echo "local-gate: --php must be X.Y[ X.Y...] on one line: '$phps'" >&2; exit 64; }
read -ra PHPS <<<"$phps"
[ "${#PHPS[@]}" -gt 0 ] || { echo "local-gate: --php is empty: nothing would run" >&2; exit 64; }
declare -A seen_php=()
for v in "${PHPS[@]}"; do
  [ -n "${PHP_IMAGE[$v]:-}" ] || { echo "local-gate: no pinned image for PHP '$v' (pinned: ${!PHP_IMAGE[*]})" >&2; exit 64; }
  [ -z "${seen_php[$v]:-}" ] || { echo "local-gate: PHP $v named twice" >&2; exit 64; }
  seen_php[$v]=1
done
command -v docker >/dev/null || { echo "local-gate: docker not found" >&2; exit 69; }
setup_fail() { echo "FAIL setup ($1)"; echo "local-gate: setup did not work; no stage ran"; exit 1; }

tmproot=${LOCAL_GATE_TMP:-$HOME/.cache/car-coop-gate}
mkdir -p "$tmproot" || setup_fail "cannot create $tmproot"
work=$(mktemp -d "$tmproot/run.XXXXXX") || setup_fail "mktemp in $tmproot"
cleanup() { if [ "$keep" = 1 ]; then echo "local-gate: work dir kept: $work"; else rm -rf "$work"; fi; }
trap cleanup EXIT

# The tree under test, as a plain copy.
mkdir "$work/src" || setup_fail "mkdir $work/src"
# Local secret files never enter the copy, on either path (a tracked one included), and the copy is checked after.
SECRET_EXCLUDES=(--exclude=.env.local --exclude='.env.*.local' --exclude=.env.local.php --exclude=config/jwt
  --exclude=auth.json --exclude=.npmrc --exclude='config/secrets/*/*.decrypt.private.php')
if [ -n "$src" ]; then
  [ -d "$src" ] || { echo "local-gate: no such dir: $src" >&2; exit 66; }
  tar -C "$src" --exclude=./vendor --exclude=./node_modules --exclude=./var --exclude=./.git -cf - . \
    | tar -C "$work/src" "${SECRET_EXCLUDES[@]}" -xf - || setup_fail "copy of $src"
else
  git -C "$here" archive HEAD | tar -C "$work/src" "${SECRET_EXCLUDES[@]}" -xf - || setup_fail "git archive HEAD"
fi
left=$(cd "$work/src" && find . \( -name .env.local -o -name '.env.*.local' -o -name .env.local.php -o -name auth.json \
  -o -name .npmrc -o -name '*.decrypt.private.php' -o -path ./config/jwt \) -print 2>/dev/null)
[ -z "$left" ] || setup_fail "local secrets still in the copy: $(echo $left)"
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
    run "$img" none "$tree" "${jenv[@]}" -- php bin/phpunit --testsuite "$suite" --fail-on-empty-test-suite >"$logs/$s-$v.log" 2>&1
    report "$s@$v" $? "$logs/$s-$v.log"
  done
done

[ "$audited" = 0 ] && want composer-audit && skip composer-audit "no PHP leg installed its dependencies"

if want npm-audit; then
  # the manifests must be regular files in the copy: cp follows a symlink on the HOST, so a link to a file outside the
  # tree would carry that file into the container. A refused manifest and a failed copy are told apart (r5 f7).
  if ! { [ -f "$work/src/package.json" ] && [ ! -L "$work/src/package.json" ] && [ -f "$work/src/package-lock.json" ] \
         && [ ! -L "$work/src/package-lock.json" ]; }; then
    skip npm-audit "package.json or package-lock.json missing from the tree, or not a regular file"
  elif ! { mkdir "$work/npm" && cp -P "$work/src/package.json" "$work/src/package-lock.json" "$work/npm/"; }; then
    skip npm-audit "setup: could not copy the manifests into $work/npm"
  else
    run "$NODE_IMAGE" bridge "$work/npm" -- npm audit --package-lock-only >"$logs/npm-audit.log" 2>&1
    report npm-audit $? "$logs/npm-audit.log"
  fi
fi

echo "local-gate: $fails failed stage(s)${logs_note:-}"
[ "$fails" -eq 0 ] && exit 0
exit $(( fails > 125 ? 125 : fails ))
