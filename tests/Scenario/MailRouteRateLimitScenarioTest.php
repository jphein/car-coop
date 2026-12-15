<?php

namespace App\Tests\Scenario;

/**
 * Open sign-up: the routes that mail an address a stranger typed are capped per address
 * (3 per hour) and per IP (20 per hour). Over the cap nothing is sent and the answer is
 * the same as for any other address.
 */
final class MailRouteRateLimitScenarioTest extends ScenarioTestCase
{
    public function testResendVerificationStopsMailingAfterThreeRequestsForOneAddress(): void
    {
        $this->createUser('unverified-limit@test.local', verified: false);

        for ($i = 0; $i < 5; ++$i) {
            $this->client->request('GET', '/register/check-email');
            $this->client->request('POST', '/register/resend-verification', [
                'email' => 'unverified-limit@test.local',
                '_token' => $this->csrf('resend_verification'),
            ]);
            $this->assertResponseRedirects('/register/check-email');
        }

        // five requests, three mails
        self::assertEmailCount(3);
    }

    public function testPasswordResetStopsMailingAfterThreeRequestsAndAnswersTheSame(): void
    {
        $this->createUser('reset-limit@test.local');

        $locations = [];
        for ($i = 0; $i < 5; ++$i) {
            $crawler = $this->client->request('GET', '/en/reset-password');
            $this->ageRegistrationFormSession();
            $form = $crawler->filterXPath('//form')->form(['reset_password_request_form[email]' => 'reset-limit@test.local']);
            $this->client->submit($form);
            $locations[] = $this->client->getResponse()->headers->get('Location');
        }

        self::assertEmailCount(3);
        self::assertCount(1, array_unique($locations), 'over the cap the answer must not differ');
    }

    public function testRegistrationIsRefusedWith429AfterThreeAttemptsForOneAddress(): void
    {
        $status = null;
        for ($i = 0; $i < 4; ++$i) {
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
            $status = $this->client->getResponse()->getStatusCode();
        }

        // the 1st attempt created the account; later ones fail validation as duplicates or hit the cap,
        // and by the 4th the cap answer wins
        self::assertSame(429, $status);
    }

    public function testForgedForwardedForFromAnUntrustedPeerIsIgnored(): void
    {
        // No proxy is trusted in the test env: every request comes from 127.0.0.1 whatever X-Forwarded-For says,
        // so rotating that header must not give each request its own per-IP bucket (cap: 20 per hour).
        for ($i = 0; $i < 22; ++$i) {
            $this->createUser("forge-$i@test.local", verified: false);
        }

        for ($i = 0; $i < 22; ++$i) {
            $this->client->request('GET', '/register/check-email');
            $this->client->request('POST', '/register/resend-verification', [
                'email' => "forge-$i@test.local",
                '_token' => $this->csrf('resend_verification'),
            ], [], ['HTTP_X_FORWARDED_FOR' => "203.0.113.$i"]);
        }

        self::assertEmailCount(20);
    }

    private function csrf(string $id): string
    {
        return static::getContainer()->get('security.csrf.token_manager')->getToken($id)->getValue();
    }
}
