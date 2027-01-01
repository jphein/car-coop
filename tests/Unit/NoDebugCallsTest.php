<?php

namespace App\Tests\Unit;

use PHPUnit\Framework\TestCase;

/** No dd(), dump() or var_dump() is left in src/: each stops or pollutes a request, and dd() is missing in prod. */
final class NoDebugCallsTest extends TestCase
{
    public function testSrcHasNoDebugCalls(): void
    {
        $src = \dirname(__DIR__, 2).'/src';
        $found = [];
        $scanned = 0;
        foreach (new \RecursiveIteratorIterator(new \RecursiveDirectoryIterator($src, \FilesystemIterator::SKIP_DOTS)) as $file) {
            if ('php' !== $file->getExtension()) {
                continue;
            }
            ++$scanned;
            $tokens = \PhpToken::tokenize((string) file_get_contents($file->getPathname()));
            foreach ($tokens as $i => $token) {
                if (!$token->is(\T_STRING) || !\in_array(strtolower($token->text), ['dd', 'dump', 'var_dump'], true)) {
                    continue;
                }
                for ($j = $i - 1; $j >= 0 && $tokens[$j]->isIgnorable(); --$j) {
                }
                $prev = $tokens[$j] ?? null;
                $next = $tokens[$i + 1] ?? null;
                if ($prev?->is([\T_OBJECT_OPERATOR, \T_NULLSAFE_OBJECT_OPERATOR, \T_DOUBLE_COLON, \T_FUNCTION]) || '(' !== $next?->text) {
                    continue; // a method, a declaration, or not a call
                }
                $found[] = substr($file->getPathname(), \strlen($src) + 1).':'.$token->line;
            }
        }

        self::assertGreaterThan(50, $scanned, 'control: the scan read the app\'s files');
        self::assertSame([], $found);
    }
}
