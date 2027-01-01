<?php

namespace App\Tests\Unit;

use PHPUnit\Framework\TestCase;
use Symfony\Component\HttpKernel\Kernel;

/**
 * The app runs on Symfony 7.4 LTS (docs/SYMFONY-7.4.md, step 3): api-platform/core 4.4+, which carries its security
 * fixes, requires symfony/* ^7.4.
 */
final class SymfonyVersionTest extends TestCase
{
    public function testTheKernelIsSymfony74(): void
    {
        self::assertSame(7, Kernel::MAJOR_VERSION, 'Symfony '.Kernel::VERSION);
        self::assertSame(4, Kernel::MINOR_VERSION, 'Symfony '.Kernel::VERSION);
    }
}
