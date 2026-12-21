<?php

namespace App\Tests\Scenario;

/**
 * GET /up is the uptime probe's target: 200 for anyone, no login redirect, no session cookie, never cached.
 */
class HealthEndpointScenarioTest extends ScenarioTestCase
{
    public function testUpAnswersWithoutASession(): void
    {
        $this->client->request('GET', '/up');

        self::assertResponseStatusCodeSame(200);
        $response = $this->client->getResponse();
        self::assertSame("ok\n", $response->getContent());
        self::assertStringStartsWith('text/plain', (string) $response->headers->get('Content-Type'));
        self::assertSame([], $response->headers->getCookies(), 'the probe must not start a session');
        self::assertStringContainsString('no-store', (string) $response->headers->get('Cache-Control'));
    }

    public function testUpAnswersHead(): void
    {
        $this->client->request('HEAD', '/up');

        self::assertResponseStatusCodeSame(200);
        self::assertSame([], $this->client->getResponse()->headers->getCookies());
    }

    public function testUpRefusesWrites(): void
    {
        $this->client->request('POST', '/up');

        self::assertResponseStatusCodeSame(405);
    }

    public function testLoginStillRedirectsForAnAdminPage(): void
    {
        $this->client->request('GET', '/admin/car/show');

        self::assertResponseRedirects('/en/login');
    }
}
