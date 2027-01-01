<?php

namespace App\Tests\Unit;

use PHPUnit\Framework\TestCase;

/** A route is declared with #[Route]: Symfony 7 reads attributes only, so a docblock @Route declares nothing and the path silently 404s. */
final class NoDocblockRoutesTest extends TestCase
{
    public function testNoRouteIsDeclaredOnlyInADocblock(): void
    {
        $src = \dirname(__DIR__, 2).'/src';
        $found = [];
        $scanned = 0;
        foreach (new \RecursiveIteratorIterator(new \RecursiveDirectoryIterator($src, \FilesystemIterator::SKIP_DOTS)) as $file) {
            if ('php' !== $file->getExtension()) {
                continue;
            }
            ++$scanned;
            foreach (\PhpToken::tokenize((string) file_get_contents($file->getPathname())) as $token) {
                if ($token->is(\T_DOC_COMMENT) && preg_match('/@Route\s*\(/', $token->text)) {
                    $found[] = substr($file->getPathname(), \strlen($src) + 1).':'.$token->line;
                }
            }
        }

        self::assertGreaterThan(50, $scanned, 'control: the scan read the app\'s files');
        self::assertSame([], $found);
    }
}
