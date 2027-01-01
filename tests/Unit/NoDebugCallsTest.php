<?php

namespace App\Tests\Unit;

use PHPUnit\Framework\Attributes\DataProvider;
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
            foreach (self::debugCallLines((string) file_get_contents($file->getPathname())) as $line) {
                $found[] = substr($file->getPathname(), \strlen($src) + 1).':'.$line;
            }
        }

        self::assertGreaterThan(50, $scanned, 'control: the scan read the app\'s files');
        self::assertSame([], $found);
    }

    /** @return iterable<string, array{string, list<int>}> */
    public static function callForms(): iterable
    {
        yield 'dd()' => ['<?php dd($x);', [1]];
        yield 'dump()' => ['<?php dump($x);', [1]];
        yield 'var_dump()' => ['<?php var_dump($x);', [1]];
        yield 'fully qualified \dd()' => ['<?php \dd($x);', [1]];
        yield 'fully qualified \dump()' => ['<?php \dump($x);', [1]];
        yield 'fully qualified \var_dump()' => ['<?php \var_dump($x);', [1]];
        yield 'a space before the paren' => ['<?php dd ($x);', [1]];
        yield 'a comment before the paren' => ["<?php\n\\dump /* x */ (\$x);", [2]];
        yield 'upper case' => ['<?php DD($x);', [1]];
        yield 'not a call: a method' => ['<?php $x->dump(1); $x?->dd(1);', []];
        yield 'not a call: a static method' => ['<?php Foo::dump(1);', []];
        yield 'not a call: a declaration' => ['<?php function dump($x) {}', []];
        yield 'not a call: a constant' => ['<?php echo dd;', []];
        yield 'not a call: another namespace\'s function' => ['<?php Foo\dd($x);', []];
    }

    /** @param list<int> $lines */
    #[DataProvider('callForms')]
    public function testTheScanFindsEachCallForm(string $code, array $lines): void
    {
        self::assertSame($lines, self::debugCallLines($code));
    }

    /** @return list<int> the lines of the dd(), dump() and var_dump() calls in $code */
    private static function debugCallLines(string $code): array
    {
        $tokens = \PhpToken::tokenize($code);
        $lines = [];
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
            $lines[] = $token->line;
        }

        return $lines;
    }
}
