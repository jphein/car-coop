<?php

namespace App\Tests\Scenario;

use App\Security\MailRouteLimiter;
use Symfony\Component\BrowserKit\Cookie;
use Symfony\Component\HttpFoundation\Request;

/**
 * Open sign-up: the routes that mail an address a stranger typed are capped per address
 * (3 per hour) and per client IP (20 per hour). Over the cap nothing is sent and the answer
 * is the same as for any other address.
 */
final class MailRouteRateLimitScenarioTest extends ScenarioTestCase
{
    protected function setUp(): void
    {
        parent::setUp();
        // the limiter state lives in the kernel's array cache: keep one kernel across requests
        $this->client->disableReboot();
    }

    public function testAddressBucketAllowsThreeThenRefuses(): void
    {
        $limiter = static::getContainer()->get(MailRouteLimiter::class);
        $request = Request::create('/', 'POST', server: ['REMOTE_ADDR' => '198.51.100.7']);

        self::assertTrue($limiter->accept($request, 'one@test.local'));
        self::assertTrue($limiter->accept($request, 'ONE@test.local '), 'case and padding do not make a new address');
        self::assertTrue($limiter->accept($request, 'one@test.local'));
        self::assertFalse($limiter->accept($request, 'one@test.local'));
        // another address from the same IP still has room
        self::assertTrue($limiter->accept($request, 'two@test.local'));
    }

    public function testIpBucketAllowsTwentyThenRefusesEvenForNewAddresses(): void
    {
        $limiter = static::getContainer()->get(MailRouteLimiter::class);
        $request = Request::create('/', 'POST', server: ['REMOTE_ADDR' => '198.51.100.8']);

        for ($i = 0; $i < 20; ++$i) {
            self::assertTrue($limiter->accept($request, "ip-$i@test.local"), "request $i");
        }
        self::assertFalse($limiter->accept($request, 'fresh@test.local'));
        // a different client is unaffected
        self::assertTrue($limiter->accept(Request::create('/', 'POST', server: ['REMOTE_ADDR' => '198.51.100.9']), 'fresh@test.local'));
    }

    public function testResendVerificationStopsMailingAfterThreeRequestsForOneAddress(): void
    {
        $this->createUser('unverified-limit@test.local', verified: false);
        $token = $this->resendToken();

        $locations = [];
        for ($i = 0; $i < 5; ++$i) {
            $this->client->request('POST', '/register/resend-verification', [
                'email' => 'unverified-limit@test.local',
                '_token' => $token,
            ]);
            $locations[] = $this->client->getResponse()->headers->get('Location');
        }

        self::assertEmailCount(3);
        self::assertSame(['/register/check-email'], array_values(array_unique($locations)), 'over the cap the answer must not differ');
    }

    public function testForgedForwardedForFromAnUntrustedPeerIsIgnored(): void
    {
        // No proxy is trusted in the test env: every request comes from 127.0.0.1 whatever X-Forwarded-For says,
        // so rotating that header must not give each request its own per-IP bucket (cap: 20 per hour).
        for ($i = 0; $i < 22; ++$i) {
            $this->createUser("forge-$i@test.local", verified: false);
        }
        $token = $this->resendToken();

        for ($i = 0; $i < 22; ++$i) {
            $this->client->request('POST', '/register/resend-verification', [
                'email' => "forge-$i@test.local",
                '_token' => $token,
            ], [], ['HTTP_X_FORWARDED_FOR' => "203.0.113.$i"]);
        }

        self::assertEmailCount(20);
    }

    public function testPasswordResetOverTheIpCapSendsNothingAndAnswersTheSame(): void
    {
        $this->createUser('reset-limit@test.local');
        $this->exhaustIpBucketOfTheTestClient();

        $crawler = $this->client->request('GET', '/en/reset-password');
        $this->ageRegistrationFormSession();
        $form = $crawler->filterXPath('//form')->form(['reset_password_request_form[email]' => 'reset-limit@test.local']);
        $this->client->submit($form);

        self::assertEmailCount(0);
        $this->assertResponseRedirects('/en/reset-password/check-email');
    }

    public function testRegistrationOverTheIpCapIsRefusedWith429(): void
    {
        $this->exhaustIpBucketOfTheTestClient();

        $crawler = $this->client->request('GET', '/en/register');
        $this->ageRegistrationFormSession();
        $form = $crawler->filterXPath('//form')->form([
            'registration_form[email]' => 'signup-limit@test.local',
            'registration_form[name]' => 'Limit Test',
            'registration_form[locale]' => 'en',
            'registration_form[plainPassword]' => 'ScenarioPass123!',
            'registration_form[agreeTerms]' => 1,
            'registration_form[website]' => '',
        ]);
        $this->client->submit($form);

        $this->assertResponseStatusCodeSame(429);
        self::assertEmailCount(0);
        self::assertNull($this->em()->getRepository(\App\Entity\User::class)->findOneBy(['email' => 'signup-limit@test.local']));
    }

    /** A session that already holds an address, so the check-email page renders the resend form with its CSRF token. */
    private function resendToken(): string
    {
        $session = static::getContainer()->get('session.factory')->createSession();
        $session->set('check_email_address', 'someone@test.local');
        $session->save();
        $this->client->getCookieJar()->set(new Cookie($session->getName(), $session->getId()));

        $crawler = $this->client->request('GET', '/register/check-email');

        return (string) $crawler->filterXPath('//form[@action="/register/resend-verification"]//input[@name="_token"]')->attr('value');
    }

    private function exhaustIpBucketOfTheTestClient(): void
    {
        $limiter = static::getContainer()->get(MailRouteLimiter::class);
        $request = Request::create('/', 'POST', server: ['REMOTE_ADDR' => '127.0.0.1']);
        for ($i = 0; $i < 20; ++$i) {
            $limiter->accept($request, "burn-$i@test.local");
        }
    }
}
