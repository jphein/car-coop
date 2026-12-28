<?php

namespace App\Tests\Scenario;

use Symfony\Component\Mime\Email;

/**
 * Absolute links in pages and e-mails are built from the request's Host. With TRUSTED_HOSTS set (the test
 * environment trusts only localhost), a request carrying any other Host gets 400 before a page or e-mail is built.
 */
final class TrustedHostScenarioTest extends ScenarioTestCase
{
    public function testAnotherHostIsRefused(): void
    {
        $this->client->request('GET', '/en/login', server: ['HTTP_HOST' => 'other.example']);

        self::assertResponseStatusCodeSame(400);
    }

    public function testTheTrustedHostIsServed(): void
    {
        $this->client->request('GET', '/en/login');

        self::assertResponseIsSuccessful();
    }

    public function testAnotherHostSendsNoInvitationEmail(): void
    {
        $this->inviteThroughForm(['HTTP_HOST' => 'other.example']);

        self::assertResponseStatusCodeSame(400);
        self::assertEmailCount(0);
    }

    /** The control for the test above: from the trusted host the invitation goes out, its link under that host. */
    public function testTheTrustedHostSendsTheInvitationWithItsOwnLink(): void
    {
        $this->inviteThroughForm([]);

        self::assertEmailCount(1);
        $mail = self::getMailerMessage(0);
        self::assertInstanceOf(Email::class, $mail);
        self::assertStringContainsString('http://localhost/', (string) $mail->getHtmlBody());
    }

    /** @param array<string, string> $server */
    private function inviteThroughForm(array $server): void
    {
        $admin = $this->createUser('host-admin@test.local');
        $this->createCarMembership($admin, 'Host Car');
        $this->client->loginUser($admin);

        $page = $this->client->request('GET', '/admin/user/invite');
        self::assertResponseIsSuccessful();
        $form = $page->filterXPath('//form[.//select]')->form();
        $form['form[entries][0][email]'] = 'host-invitee@test.local';

        // a relative path, so the request carries the Host given here instead of the one in the form's absolute action
        $this->client->request('POST', (string) parse_url($form->getUri(), PHP_URL_PATH), $form->getPhpValues(), server: $server);
    }
}
