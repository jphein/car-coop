#!/usr/bin/env bash
# scripts/local-gate-red.sh: proves scripts/local-gate.sh can see a failure.
#   1. positive control: HEAD as committed, unit stage only -> must print "PASS unit@8.5" and exit 0
#   2. planted red: the same tree plus one failing assertion in tests/Unit -> must print "FAIL unit@8.5", exit >= 1
# Exit 0 only when both hold. Runs on a copy (git archive HEAD); the repo is never touched.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
tmproot=${LOCAL_GATE_TMP:-$HOME/.cache/car-coop-gate}
mkdir -p "$tmproot"
t=$(mktemp -d "$tmproot/red.XXXXXX"); trap 'rm -rf "$t"' EXIT
git -C "$here" archive HEAD | tar -C "$t" -xf -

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
out=$(bash "$here/scripts/local-gate.sh" --src "$t" --php 8.5 --only unit); rc=$?
echo "$out" | sed 's/^/planted: /'
case "$out" in *"FAIL unit@8.5"*) [ "$rc" -ge 1 ] || bad=1 ;; *) bad=1 ;; esac
[ "$bad" = 0 ] && echo "local-gate-red: ok (control green, planted red rc $rc)" || echo "local-gate-red: BROKEN"
exit "$bad"
