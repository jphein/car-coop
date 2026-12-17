<?php

namespace App\Tests\Unit\Format;

use PHPUnit\Framework\TestCase;

/**
 * Flow 79e42101: the credit footer must sit flush, with no page-coloured band above it (margin-top) or, on narrow
 * screens, below it (the body's 64 px bottom padding). A source scan of the stylesheet.
 */
class FooterSpacingTest extends TestCase
{
    private function css(): string
    {
        $css = (string) file_get_contents(dirname(__DIR__, 3) . '/assets/styles/techporch.css');
        self::assertStringContainsString('.tp-credit', $css, 'positive control: the footer rule is in the file');

        return $css;
    }

    public function testFooterHasNoTopMargin(): void
    {
        self::assertMatchesRegularExpression('/\.tp-credit\s*\{[^}]*margin-top:\s*0\b/s', $this->css());
    }

    public function testNarrowScreensDropTheBodyBottomPadding(): void
    {
        self::assertMatchesRegularExpression('/max-width:\s*991\.98px\)\s*\{[^}]*body\s*\{\s*padding-bottom:\s*0;/s', $this->css());
    }
}
