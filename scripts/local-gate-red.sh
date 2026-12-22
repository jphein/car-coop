#!/usr/bin/env bash
# scripts/local-gate-red.sh: proves scripts/local-gate.sh can see a failure.
#   1. positive control: HEAD as committed, unit stage only -> must print "PASS unit@8.5" and exit 0
#   2. planted red: the same tree plus one failing assertion in tests/Unit -> must print "FAIL unit@8.5", exit >= 1,
#      with its prerequisites green (PASS composer-install@8.5, PASS jwt@8.5) and the unit log showing exactly one
#      assertion failure, no error, the planted test's name and its message, so the red is the planted assertion and
#      not an install, keypair or load error
#   3. parity: scripts/local-gate.sh --parity passes on the workflow and fails on a copy with one extra run: step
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
# failure reads "Class Name (FQCN)" / " ✘ Planted failure", not Class::method; both forms are accepted, the testdox
# one only with exactly one ✘ line in the log
if [ -n "$kept" ] && [ -f "$kept/logs/unit-8.5.log" ]; then ul="$r/unit-8.5.plain.log"; sed 's/\x1b\[[0-9;]*m//g' "$kept/logs/unit-8.5.log" > "$ul" || ul=""; fi
if [ -n "$ul" ] && [ -f "$ul" ] && grep -q '^FAILURES!' "$ul" && ! grep -q '^ERRORS!' "$ul" \
   && grep -Eq '^Tests: [0-9]+, Assertions: [0-9]+, Failures: 1[.,]' "$ul" && ! grep -Eq '^Tests: .*Errors: ' "$ul" \
   && grep -q 'planted by scripts/local-gate-red.sh' "$ul" && grep -q 'tests/Unit/LocalGatePlantedRedTest.php:[0-9]' "$ul" \
   && { grep -q 'LocalGatePlantedRedTest::testPlantedFailure' "$ul" \
        || { grep -qF '(App\Tests\Unit\LocalGatePlantedRed)' "$ul" && grep -q '^ ✘ Planted failure$' "$ul" && [ "$(grep -c '✘' "$ul")" = 1 ]; }; }; then
  echo "planted run: the unit log shows one assertion failure, no error: LocalGatePlantedRedTest::testPlantedFailure with its message"
else
  bad=1; echo "planted run: the unit log does not show the planted assertion as the only failure (runs: ${#runs[@]})"
  [ -n "$ul" ] && [ -f "$ul" ] && grep -E '^(FAILURES!|ERRORS!|OK|Tests: )' "$ul" | sed 's/^/  unit log: /'
fi
if bash "$here/scripts/local-gate.sh" --parity "$here/.github/workflows/tests.yml"; then
  sed 's/^\( *\)run: php bin\/phpunit --testsuite Scenario$/&\n\1run: php bin\/phpunit --testsuite Extra/' "$here/.github/workflows/tests.yml" >"$r/drift.yml"
  if ! grep -q 'testsuite Extra' "$r/drift.yml"; then bad=1; echo "parity: BROKEN (could not plant the drift)"
  elif bash "$here/scripts/local-gate.sh" --parity "$r/drift.yml" >/dev/null; then bad=1; echo "parity: a planted extra run: step was NOT seen"
  else echo "parity: ok, and a planted extra run: step is seen"; fi
else
  bad=1; echo "parity: the workflow and this gate differ (above)"
fi
[ "$bad" = 0 ] && echo "local-gate-red: ok (control green, planted red rc $rc)" || echo "local-gate-red: BROKEN"
exit "$bad"
