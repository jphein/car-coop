#!/usr/bin/env bash
# scripts/local-gate-red.sh: proves scripts/local-gate.sh can see a failure.
#   1. positive control: HEAD as committed, unit stage only -> must print "PASS unit@8.5" and exit 0
#   2. planted red: the same tree plus one failing assertion in tests/Unit -> must print "FAIL unit@8.5", exit >= 1,
#      with its prerequisites green (PASS composer-install@8.5, PASS jwt@8.5) and the unit log showing exactly one
#      assertion failure, no error, the planted test's name and its message, so the red is the planted assertion and
#      not an install, keypair or load error
#   3. parity: scripts/local-gate.sh --parity passes on the workflow and fails on two valid drifted copies (an extra
#      step, an if: on the unit step), each checked to parse as YAML with the change in place
#   4. arguments (review round 3): --php with a newline, and --parity mixed with an execution option, exit 64
#   5. secrets (review rounds 3 #3, 4 #1 #3): .env.local.php and the other local secret files, at the root and nested,
#      reach neither the --src copy nor the default (git archive) copy, even when tracked; the archive case runs THIS
#      checkout's local-gate.sh; each run must have reached its npm-audit stage; a package-lock.json that is a symlink
#      to a file outside the tree is refused (npm-audit FAIL, skipped, by the manifest check) and no npm dir is made;
#      npm must itself have run (PASS or npm's report), and seccheck refuses a docker failure (its own control);
#      --src, --php and --only given twice exit 64
#   6. empty suite (review rounds 3 #7, 4 #2): with every test removed from tests/Unit, unit@8.5 is FAIL with its
#      prerequisites PASS (not skipped) and the unit log saying no tests were executed
#   7. parity (review round 4 #4): a top-level on: renamed yes:, and a duplicated top-level key, both fail --parity
# Exit 0 only when all hold. Runs on a copy (git archive HEAD); the repo is never touched. Every gate work dir goes
# under this script's own temp dir (LOCAL_GATE_TMP is set to it), and cleanup removes that dir only.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tmproot=${LOCAL_GATE_TMP:-$HOME/.cache/car-coop-gate}
mkdir -p "$tmproot" || { echo "local-gate-red: BROKEN (cannot create $tmproot)"; exit 1; }
r=$(mktemp -d "$tmproot/red.XXXXXX") || { echo "local-gate-red: BROKEN (mktemp)"; exit 1; }
trap 'rm -rf "$r"' EXIT
t="$r/tree"; export LOCAL_GATE_TMP="$r/gate"
mkdir "$t" "$LOCAL_GATE_TMP" || { echo "local-gate-red: BROKEN (mkdir under $r)"; exit 1; }
git -C "$here" archive HEAD | tar -C "$t" -xf - || { echo "local-gate-red: BROKEN (git archive HEAD)"; exit 1; }

bad=0
out=$(bash "$here/scripts/local-gate.sh" --src "$t" --php 8.5 --only unit); rc=$?
echo "$out" | sed 's/^/control: /'
case "$out" in *"PASS unit@8.5"*) [ "$rc" = 0 ] || bad=1 ;; *) bad=1 ;; esac
[ "$bad" = 0 ] && echo "control ok (rc $rc)" || echo "control BROKEN (rc $rc): the gate cannot see green, so its red means nothing"

cat >"$t/tests/Unit/LocalGatePlantedRedTest.php" <<'EOF'
<?php

namespace App\Tests\Unit;

use PHPUnit\Framework\TestCase;

final class LocalGatePlantedRedTest extends TestCase
{
    public function testPlantedFailure(): void
    {
        self::assertSame(1, 2, 'planted by scripts/local-gate-red.sh');
    }
}
EOF
[ -s "$t/tests/Unit/LocalGatePlantedRedTest.php" ] || { echo "local-gate-red: BROKEN (planted test not written)"; exit 1; }
out=$(bash "$here/scripts/local-gate.sh" --src "$t" --php 8.5 --only unit --keep); rc=$?
echo "$out" | sed 's/^/planted: /'
# the kept run dir is found under our own LOCAL_GATE_TMP (the control run removed its own), never parsed from output
shopt -s nullglob; runs=("$LOCAL_GATE_TMP"/run.*); shopt -u nullglob
kept=""; [ "${#runs[@]}" = 1 ] && [ -d "${runs[0]}" ] && kept=${runs[0]}
case "$out" in *"FAIL unit@8.5"*) [ "$rc" -ge 1 ] || bad=1 ;; *) bad=1 ;; esac
case "$out" in *"PASS composer-install@8.5"*) ;; *) bad=1; echo "planted run: composer-install did not pass, so its red proves nothing" ;; esac
case "$out" in *"PASS jwt@8.5"*) ;; *) bad=1; echo "planted run: jwt did not pass, so its red proves nothing" ;; esac
ul=""
# phpunit colours its summary (ANSI escapes); match on a plain copy. phpunit.xml.dist sets testdox="true", so the
# failure reads "Local Gate Planted Red (App\Tests\Unit\LocalGatePlantedRed)" / " ✘ Planted failure", not Class::method
# (phpunit 12.5's testdox drops the Test suffix from the shown class name too; review round 3 #5 asked for the full
# FQCN, so the header is matched as one whole line with the suffix optional, and the matched lines are printed as the
# evidence of what the real log said); the testdox form counts only with exactly one ✘ line in the log
if [ -n "$kept" ] && [ -f "$kept/logs/unit-8.5.log" ]; then ul="$r/unit-8.5.plain.log"; sed 's/\x1b\[[0-9;]*m//g' "$kept/logs/unit-8.5.log" > "$ul" || ul=""; fi
if [ -n "$ul" ] && [ -f "$ul" ] && grep -q '^FAILURES!' "$ul" && ! grep -q '^ERRORS!' "$ul" \
   && grep -Eq '^Tests: [0-9]+, Assertions: [0-9]+, Failures: 1[.,]' "$ul" && ! grep -Eq '^Tests: .*Errors: ' "$ul" \
   && grep -q 'planted by scripts/local-gate-red.sh' "$ul" && grep -q 'tests/Unit/LocalGatePlantedRedTest.php:[0-9]' "$ul" \
   && { grep -q 'LocalGatePlantedRedTest::testPlantedFailure' "$ul" \
        || { grep -Eq '^Local Gate Planted Red \(App\\Tests\\Unit\\LocalGatePlantedRed(Test)?\)$' "$ul" && grep -q '^ ✘ Planted failure$' "$ul" && [ "$(grep -c '✘' "$ul")" = 1 ]; }; }; then
  echo "planted run: the unit log shows one assertion failure, no error: LocalGatePlantedRedTest::testPlantedFailure with its message"
  grep -E 'LocalGatePlantedRed' "$ul" | head -n 3 | sed 's/^/  unit log: /'
else
  bad=1; echo "planted run: the unit log does not show the planted assertion as the only failure (runs: ${#runs[@]})"
  [ -n "$ul" ] && [ -f "$ul" ] && grep -E '^(FAILURES!|ERRORS!|OK|Tests: )' "$ul" | sed 's/^/  unit log: /'
fi
wf="$here/.github/workflows/tests.yml"
plant() {  # plant NAME SED-EXPR PY-CHECK: a drifted copy that is valid YAML with the change in place must fail --parity
  sed "$2" "$wf" >"$r/drift-$1.yml"
  if ! python3 -c "import sys, yaml; t = open(sys.argv[1]).read(); d = yaml.load(t, Loader=yaml.BaseLoader); s = d['jobs']['phpunit']['steps']; sys.exit(0 if ($3) else 1)" "$r/drift-$1.yml"; then
    bad=1; echo "parity: BROKEN (could not plant a valid $1 drift)"
  elif bash "$here/scripts/local-gate.sh" --parity "$r/drift-$1.yml" >"$r/drift-$1.out"; then
    bad=1; echo "parity: a planted $1 was NOT seen"
  else echo "parity: a planted $1 is seen"; sed 's/^/  /' "$r/drift-$1.out"; fi
}
if bash "$here/scripts/local-gate.sh" --parity "$wf"; then
  n0=$(python3 -c "import sys, yaml; print(len(yaml.safe_load(open(sys.argv[1]))['jobs']['phpunit']['steps']))" "$wf")
  plant extra-step 's/^\( *\)run: php bin\/phpunit --testsuite Scenario$/&\n      - name: Extra check\n        run: echo extra-check/' \
    "len(s) == $n0 + 1 and s[-1] == {'name': 'Extra check', 'run': 'echo extra-check'}"
  plant unit-if 's/^\( *\)run: php bin\/phpunit --testsuite Unit$/&\n\1if: false/' \
    "any(x.get('run') == 'php bin/phpunit --testsuite Unit' and x.get('if') == 'false' for x in s)"
  plant yes-for-on 's/^on:$/yes:/' "'yes' in d and 'on' not in d"
  plant duplicate-key 's/^permissions:$/&\n  contents: read\npermissions:/' "t.count('\npermissions:') == 2 and d['permissions'] == {'contents': 'read'}"
else
  bad=1; echo "parity: the workflow and this gate differ (above)"
fi

# arguments: refused before anything runs (exit 64); a bounded run so a regression that starts the gate cannot hang
argcase() {  # argcase LABEL ARGS...: must exit 64
  local rc; LOCAL_GATE_TMP="$r/args" timeout 30 bash "$here/scripts/local-gate.sh" "${@:2}" >"$r/args.out" 2>&1; rc=$?
  if [ "$rc" = 64 ]; then echo "args: $1 refused (64)"; else bad=1; echo "args: $1 NOT refused (rc $rc)"; sed 's/^/  /' "$r/args.out" | head -n 5; fi
}
mkdir -p "$r/args"
argcase "--php with a newline" --php $'8.5\n8.4' --only unit
argcase "--php with a tab" --php $'8.5\t8.4' --only unit
argcase "--only then --parity" --only unit --parity "$wf"
argcase "--parity then --only" --parity "$wf" --only unit
argcase "--keep with --parity" --keep --parity "$wf"
argcase "--php twice" --php 8.4 --php 8.5 --only unit          # r5 f6: the second used to replace the first
argcase "--only twice" --only unit --only npm-audit
argcase "--src twice" --src "$t" --src "$t" --only npm-audit

# secrets: planted local secret files never reach the copy under test, on either path, at the root or nested
SECRETS=".env.local .env.test.local .env.local.php config/jwt/private.pem auth.json .npmrc config/secrets/prod/prod.decrypt.private.php
 sub/.env.local.php sub/dir/auth.json public/.npmrc sub/.env.dev.local"
plant_secrets() { local d=$1 f; for f in $SECRETS; do mkdir -p "$d/$(dirname "$f")" && echo planted-not-a-secret >"$d/$f" || return 1; done; }
kept_run() {  # kept_run GATE-TMP: the one kept run dir, or empty
  local runs; shopt -s nullglob; runs=("$1"/run.*); shopt -u nullglob
  [ "${#runs[@]}" = 1 ] && [ -d "${runs[0]}" ] && echo "${runs[0]}"
}
seccheck() {  # seccheck LABEL GATE-TMP OUT: the run reached npm-audit, npm itself ran, and its kept src has none of SECRETS
  local k f left=""; k=$(kept_run "$2")
  if [ -z "$k" ] || [ ! -f "$k/src/composer.json" ]; then bad=1; echo "secrets: $1: no kept copy to read"; return; fi
  if grep -q '^FAIL setup' "$3" || ! grep -Eq '^(PASS npm-audit|FAIL npm-audit \(rc )' "$3"; then
    bad=1; echo "secrets: $1: the run did not reach its npm-audit stage:"; sed 's/^/  /' "$3" | head -n 5; return; fi
  # r5 f3: a docker, pull or start failure also reports "FAIL npm-audit (rc N)"; npm must have run: PASS, or npm's own report
  if ! grep -q '^PASS npm-audit' "$3" && ! grep -Eq '^# npm audit report|found [0-9]+ vulnerabilit|^[0-9]+ vulnerabilit' "$k/logs/npm-audit.log" 2>/dev/null; then
    bad=1; echo "secrets: $1: npm-audit failed without npm's own report (docker or image failure?), so the container never ran npm:"; tail -n 3 "$k/logs/npm-audit.log" 2>&1 | sed 's/^/  /'; return; fi
  for f in $SECRETS; do [ -e "$k/src/$f" ] && left="$left $f"; done
  if [ -z "$left" ]; then echo "secrets: $1: none of the planted files is in the copy; npm-audit ran"; else bad=1; echo "secrets: $1: in the copy:$left"; fi
}
# seccheck's own control (r5 f3): a run whose npm-audit "failed" because docker never started the container must not count
sc="$r/sec-ctl"; mkdir -p "$sc/gate/run.ctl/src" "$sc/gate/run.ctl/logs" && : >"$sc/gate/run.ctl/src/composer.json" \
  && echo "docker: Error response from daemon: failed to create task for container: exit status 1" >"$sc/gate/run.ctl/logs/npm-audit.log" \
  && printf 'FAIL npm-audit (rc 125)\nlocal-gate: 1 failed stage(s)\n' >"$sc/out" || { bad=1; echo "secrets: BROKEN (seccheck control)"; }
ctl=$(bad=0; seccheck "control: docker failure" "$sc/gate" "$sc/out"; echo "bad=$bad")
if grep -q 'without npm.s own report' <<<"$ctl" && grep -qx 'bad=1' <<<"$ctl"; then echo "secrets: seccheck refuses a docker failure as proof that npm ran"
else bad=1; echo "secrets: seccheck took a docker failure as npm having run:"; sed 's/^/  /' <<<"$ctl"; fi
s1="$r/sec-src"; mkdir -p "$s1/gate" && cp -a "$t" "$s1/tree" && plant_secrets "$s1/tree" || { bad=1; echo "secrets: BROKEN (plant for --src)"; }
LOCAL_GATE_TMP="$s1/gate" bash "$here/scripts/local-gate.sh" --src "$s1/tree" --only npm-audit --keep >"$s1/out" 2>&1
seccheck "--src" "$s1/gate" "$s1/out"
# the archive path, with THIS checkout's local-gate.sh committed into a throwaway repo beside the tracked secrets
s2="$r/sec-archive"; mkdir -p "$s2/gate"
if git -C "$here" archive HEAD | { mkdir "$s2/repo" && tar -C "$s2/repo" -xf -; } && plant_secrets "$s2/repo" \
   && cp "$here/scripts/local-gate.sh" "$s2/repo/scripts/local-gate.sh" \
   && git -C "$s2/repo" init -q && git -C "$s2/repo" add -A -f && git -C "$s2/repo" -c user.name=gate -c user.email=gate@invalid commit -qm planted \
   && cmp -s "$here/scripts/local-gate.sh" <(git -C "$s2/repo" show HEAD:scripts/local-gate.sh); then
  LOCAL_GATE_TMP="$s2/gate" bash "$s2/repo/scripts/local-gate.sh" --only npm-audit --keep >"$s2/out" 2>&1
  seccheck "git archive (tracked)" "$s2/gate" "$s2/out"
else bad=1; echo "secrets: BROKEN (tracked plant for the archive path)"; fi
# a manifest that is a symlink to a host file outside the tree must not be followed into the npm dir
# the marker is made at run time: a literal would sit in this script, which is itself in the tree under test
mk="outside-$-$RANDOM-$RANDOM"
s3="$r/sec-link"; mkdir -p "$s3/gate" && cp -a "$t" "$s3/tree" && echo "$mk" >"$s3/outside.json" \
  && rm -f "$s3/tree/package-lock.json" && ln -s "$s3/outside.json" "$s3/tree/package-lock.json" || { bad=1; echo "secrets: BROKEN (symlink plant)"; }
LOCAL_GATE_TMP="$s3/gate" bash "$here/scripts/local-gate.sh" --src "$s3/tree" --only npm-audit --keep >"$s3/out" 2>&1
k3=$(kept_run "$s3/gate")
# r5 f7: the refusal must be the manifest check's own (not a failed copy), and the npm dir must not exist at all (a grep
# on a missing dir errors, and its negation used to read as absence)
if grep -qF 'FAIL npm-audit (skipped: package.json or package-lock.json missing from the tree, or not a regular file)' "$s3/out" \
   && [ -n "$k3" ] && [ -d "$k3/src" ] && [ ! -e "$k3/npm" ] && ! grep -rqsF -- "$mk" "$k3"; then
  echo "secrets: a symlinked package-lock.json is refused and its target is not copied"
else bad=1; echo "secrets: a symlinked package-lock.json was followed or not refused:"; sed 's/^/  /' "$s3/out" | head -n 5; fi

# empty suite: every test gone from tests/Unit must not read as a pass, and the red must be the empty suite itself
e="$r/empty"; mkdir -p "$e/gate" && cp -a "$t" "$e/tree" && rm -f "$e/tree/tests/Unit/LocalGatePlantedRedTest.php" \
  && find "$e/tree/tests/Unit" -name '*Test.php' -delete || { bad=1; echo "empty: BROKEN (could not empty tests/Unit)"; }
out=$(LOCAL_GATE_TMP="$e/gate" bash "$here/scripts/local-gate.sh" --src "$e/tree" --php 8.5 --only unit --keep); rc=$?
echo "$out" | sed 's/^/empty: /'
ke=$(kept_run "$e/gate"); el=""
[ -n "$ke" ] && [ -f "$ke/logs/unit-8.5.log" ] && el=$(sed 's/\x1b\[[0-9;]*m//g' "$ke/logs/unit-8.5.log")
if [ "$rc" -ge 1 ] && grep -q '^FAIL unit@8.5 (rc ' <<<"$out" && grep -q '^PASS composer-install@8.5' <<<"$out" \
   && grep -q '^PASS jwt@8.5' <<<"$out" && grep -q 'No tests executed' <<<"$el"; then
  echo "empty: an empty Unit suite is FAIL (rc $rc), prerequisites green, the log says: $(grep -m1 'No tests executed' <<<"$el")"
else
  bad=1; echo "empty: an empty Unit suite was not shown failing as an empty suite (rc $rc)"; [ -n "$el" ] && tail -n 5 <<<"$el" | sed 's/^/  unit log: /'
fi
[ "$bad" = 0 ] && echo "local-gate-red: ok (control green, planted red rc $rc)" || echo "local-gate-red: BROKEN"
exit "$bad"
