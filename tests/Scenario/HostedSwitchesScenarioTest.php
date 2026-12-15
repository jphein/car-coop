<?php

namespace App\Tests\Scenario;

/**
 * APP_REGISTRATION_OPEN=0 and APP_BOOKINGS_ENABLED=0 (the first public deployment's settings).
 */
class HostedSwitchesScenarioTest extends ScenarioTestCase
{
    protected function setUp(): void
    {
        foreach (['APP_REGISTRATION_OPEN', 'APP_BOOKINGS_ENABLED'] as $name) {
            putenv($name . '=0');
            $_SERVER[$name] = $_ENV[$name] = '0';
        }
        putenv('SUPERADMIN=boss@example.test');
        $_SERVER['SUPERADMIN'] = $_ENV['SUPERADMIN'] = 'boss@example.test';

        parent::setUp();
    }

    protected function tearDown(): void
    {
        foreach (['APP_REGISTRATION_OPEN', 'APP_BOOKINGS_ENABLED', 'SUPERADMIN'] as $name) {
            putenv($name);
            unset($_SERVER[$name], $_ENV[$name]);
        }

        parent::tearDown();
    }

    public function testLoginPageOffersNoSignUpLink(): void
    {
        $this->client->request('GET', '/en/login');
        self::assertResponseIsSuccessful();
        self::assertStringNotContainsString('/register', $this->client->getResponse()->getContent());
    }

    public function testStrangerCannotRegisterButTheSuperAdminAddressCan(): void
    {
        $this->submitRegistration('stranger@example.test');
        self::assertStringContainsString('invitation only', $this->client->getResponse()->getContent());
        self::assertNull($this->em()->getRepository(\App\Entity\User::class)->findOneBy(['email' => 'stranger@example.test']));

        $this->submitRegistration('boss@example.test');
        self::assertNotNull($this->em()->getRepository(\App\Entity\User::class)->findOneBy(['email' => 'boss@example.test']));
    }

    public function testBookingCalendarIsGone(): void
    {
        $this->createUser('member@example.test');
        $this->loginThroughForm('member@example.test', 'ScenarioPass123!');
        foreach (['/admin/booking', '/admin/booking/new', '/fc-load-events', '/api/bookings', '/caldav/', '/%61pi/bookings', '/ADMIN/booking', '/api/bookings.json'] as $path) {
            $this->client->request('GET', $path);
            self::assertResponseStatusCodeSame(404, $path);
        }
    }

    private function submitRegistration(string $email): void
    {
        $crawler = $this->client->request('GET', '/en/register');
        $this->ageRegistrationFormSession();
        $form = $crawler->filterXPath('//form')->form([
            'registration_form[email]' => $email,
            'registration_form[name]' => 'Someone',
            'registration_form[locale]' => 'en',
            'registration_form[plainPassword]' => 'ScenarioPass123!',
            'registration_form[agreeTerms]' => 1,
            'registration_form[website]' => '',
        ]);
        $this->client->submit($form);
    }
}
