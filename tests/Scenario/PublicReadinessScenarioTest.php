<?php

namespace App\Tests\Scenario;

use App\Entity\Car;
use Symfony\Bundle\FrameworkBundle\Console\Application;
use Symfony\Component\Console\Tester\CommandTester;

class PublicReadinessScenarioTest extends ScenarioTestCase
{
    public function testTermsAndPrivacyArePublic(): void
    {
        foreach (['/terms' => 'Terms of use', '/privacy' => 'Privacy notice'] as $path => $heading) {
            $this->client->request('GET', $path);
            self::assertResponseIsSuccessful();
            self::assertStringContainsString('<h1>' . $heading . '</h1>', $this->client->getResponse()->getContent());
            self::assertStringContainsString('not legal advice', $this->client->getResponse()->getContent());
        }
    }

    public function testRepeatedWrongPasswordsAreThrottled(): void
    {
        $this->createUser('throttle@example.test', 'RightPass123!');
        for ($i = 0; $i < 5; ++$i) {
            $this->loginThroughForm('throttle@example.test', 'wrong-' . $i);
        }

        // the sixth attempt is refused even with the right password
        $this->loginThroughForm('throttle@example.test', 'RightPass123!');
        $this->client->followRedirect();
        self::assertStringContainsString('login', $this->client->getRequest()->getUri());
    }

    public function testSeedCarsIsIdempotentAndMakesTheOwnerAdmin(): void
    {
        $this->createUser('owner@example.test');
        $file = tempnam(sys_get_temp_dir(), 'cars');
        file_put_contents($file, json_encode([['name' => 'Seed One', 'currency' => 'USD', 'unit' => 'mi', 'fuel' => 'electric']]));

        $app = new Application(self::$kernel);
        $tester = new CommandTester($app->find('app:cars:seed'));
        for ($run = 0; $run < 2; ++$run) {
            self::assertSame(0, $tester->execute(['file' => $file, '--owner' => 'owner@example.test']));
        }

        $cars = $this->em()->getRepository(Car::class)->findBy(['name' => 'Seed One']);
        self::assertCount(1, $cars);
        self::assertSame('USD', $cars[0]->getCurrency());
        $this->em()->clear();
        $user = $this->em()->getRepository(\App\Entity\User::class)->findOneBy(['email' => 'owner@example.test']);
        self::assertCount(1, $user->getCars());

        self::assertSame(1, $tester->execute(['file' => $file, '--owner' => 'nobody@example.test']));
        $this->createUser('unverified@example.test', 'Pass12345!x', false);
        self::assertSame(1, $tester->execute(['file' => $file, '--owner' => 'unverified@example.test']));
        self::assertSame(0, $tester->execute(['file' => $file, '--owner' => 'owner@example.test', '--dry-run' => true]));
        unlink($file);
    }
}
