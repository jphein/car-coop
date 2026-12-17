<?php

namespace App\Tests\Unit\Format;

use PHPUnit\Framework\TestCase;

/**
 * TechPorch Car Share is US-first (Flow 79e42101): dates read m/d/Y and money reads $12.50, never 16.12.2026 or
 * 12.50 $. A source scan, so a new template cannot bring the European forms back unnoticed.
 */
class UsFormatsTest extends TestCase
{
    /** @return list<string> */
    private function sources(): array
    {
        $root = dirname(__DIR__, 3);
        $out  = [];
        foreach (['src', 'templates'] as $dir) {
            $it = new \RecursiveIteratorIterator(new \RecursiveDirectoryIterator("$root/$dir", \FilesystemIterator::SKIP_DOTS));
            foreach ($it as $f) {
                if ($f->isFile() && preg_match('/\.(php|twig)$/', $f->getFilename())) {
                    $out[] = $f->getPathname();
                }
            }
        }
        self::assertNotEmpty($out, 'positive control: the scan found source files');

        return $out;
    }

    public function testNoEuropeanDayFirstDateFormat(): void
    {
        $bad = [];
        foreach ($this->sources() as $file) {
            if (preg_match('/[\'"]d\.m\.Y/', (string) file_get_contents($file))) {
                $bad[] = basename($file);
            }
        }
        self::assertSame([], $bad, 'use m/d/Y');
    }

    public function testCurrencySymbolComesBeforeTheAmount(): void
    {
        $bad = [];
        foreach ($this->sources() as $file) {
            if (str_ends_with($file, '.twig') && preg_match('/(?<!trans) \}\} \{\{ (?:carData\.)?car\.currencySymbol \}\}/', (string) file_get_contents($file))) {
                $bad[] = basename($file);
            }
        }
        self::assertSame([], $bad, 'write {{ car.currencySymbol }}{{ amount }}');
    }
}
