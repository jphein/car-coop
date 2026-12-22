#!/usr/bin/env bash
# scripts/local-gate-red.sh: proves scripts/local-gate.sh can see a failure.
#   1. positive control: HEAD as committed, unit stage only -> must print "PASS unit@8.5" and exit 0
#   2. planted red: the same tree plus one failing assertion in tests/Unit -> must print "FAIL unit@8.5", exit >= 1,
#      with its prerequisites green (PASS composer-install@8.5, PASS jwt@8.5) and the unit log naming the planted
#      test, so the red is the planted assertion and not an install or keypair failure
# Exit 0 only when both hold. Runs on a copy (git archive HEAD); the repo is never touched.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tmproot=${LOCAL_GATE_TMP:-$HOME/.cache/car-coop-gate}
mkdir -p "$tmproot" || { echo "local-gate-red: BROKEN (cannot create $tmproot)"; exit 1; }
t=$(mktemp -d "$tmproot/red.XXXXXX") || { echo "local-gate-red: BROKEN (mktemp)"; exit 1; }
kept=""; trap 'rm -rf "$t" ${kept:+"$kept"}' EXIT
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
kept=$(printf '%s\n' "$out" | sed -n 's/^local-gate: work dir kept: //p' | tail -n 1)
case "$out" in *"FAIL unit@8.5"*) [ "$rc" -ge 1 ] || bad=1 ;; *) bad=1 ;; esac
case "$out" in *"PASS composer-install@8.5"*) ;; *) bad=1; echo "planted run: composer-install did not pass, so its red proves nothing" ;; esac
case "$out" in *"PASS jwt@8.5"*) ;; *) bad=1; echo "planted run: jwt did not pass, so its red proves nothing" ;; esac
if [ -n "$kept" ] && grep -q 'LocalGatePlantedRedTest' "$kept/logs/unit-8.5.log" 2>/dev/null; then
  echo "planted run: the unit log names LocalGatePlantedRedTest"
else
  bad=1; echo "planted run: the unit log does not name the planted test (kept: ${kept:-none})"
fi
[ "$bad" = 0 ] && echo "local-gate-red: ok (control green, planted red rc $rc)" || echo "local-gate-red: BROKEN"
exit "$bad"
