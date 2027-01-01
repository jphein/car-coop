<?php

namespace App\Tests\Scenario;

use Symfony\Component\DomCrawler\Crawler;

/**
 * The brand credit bar sits after <main> and outside the upstream <footer> (hidden below 992 px), so it must be a
 * landmark of its own, or axe's region rule flags every page (the Playwright accessibility specs). It is a named
 * <section> (a region landmark), not a second <footer>: two contentinfo landmarks are a violation of their own.
 */
final class BrandCreditLandmarkScenarioTest extends ScenarioTestCase
{
    public function testTheCreditIsANamedRegionOnTheSignInPage(): void
    {
        $this->assertCreditIsANamedRegion($this->client->request('GET', '/en/login'));
    }

    public function testTheCreditIsANamedRegionOnAnAppPage(): void
    {
        $user = $this->createUser('credit-landmark@test.local');
        $this->createCarMembership($user);
        $this->loginThroughForm('credit-landmark@test.local', 'ScenarioPass123!');
        $this->followRedirectChain();

        $this->assertCreditIsANamedRegion($this->client->request('GET', '/admin/car/show'));
    }

    private function assertCreditIsANamedRegion(Crawler $crawler): void
    {
        // XPath, not CSS selectors: symfony/css-selector is not installed.
        $isCredit = 'contains(concat(" ", normalize-space(@class), " "), " tp-credit ")';

        self::assertResponseIsSuccessful();
        $credit = $crawler->filterXPath('//*['.$isCredit.']');
        self::assertCount(1, $credit, 'control: the page renders the credit bar');
        self::assertSame('section', $credit->nodeName());

        $labelledBy = (string) $credit->attr('aria-labelledby');
        self::assertNotSame('', $labelledBy, 'a section is a region landmark only with an accessible name');
        self::assertNotSame('', trim($crawler->filterXPath(sprintf('//*[@id="%s"]', $labelledBy))->text('')), 'the label names the brand');
        self::assertCount(0, $crawler->filterXPath('//footer//*['.$isCredit.']'), 'not nested in the upstream footer');
    }
}
