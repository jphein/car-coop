<?php

namespace App\Tests\Unit;

use PHPUnit\Framework\TestCase;

/** The credit footer must be full-bleed and the page (html) must carry the brand background. */
class BrandFooterStyleTest extends TestCase
{
    private function css(): string
    {
        return (string) file_get_contents(__DIR__.'/../../assets/styles/techporch.css');
    }

    public function testHtmlElementCarriesTheBrandBackground(): void
    {
        self::assertMatchesRegularExpression('/html:root,\s*html:root body\s*\{[^}]*background:\s*var\(--cc-bg\)/', $this->css());
    }

    public function testCreditBarCancelsTheContainerGutter(): void
    {
        self::assertMatchesRegularExpression('/\.tp-credit\s*\{[^}]*margin-inline:\s*calc\(var\(--bs-gutter-x/', $this->css());
    }
}
