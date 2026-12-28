<?php

namespace App\Tests\Scenario;

use App\Entity\Car;
use App\Entity\User;
use App\Entity\UserType;

/** Editing a car is for its admins (the edit page answers 403 to anyone else), so only they are offered the way there. */
final class CarAdminNavScenarioTest extends ScenarioTestCase
{
    private const NAV_EDIT_LINK = '//nav[contains(@class,"navbar")]//a[@href="/admin/car/edit"]';
    private const LIST_EDIT_BUTTON = '//button[contains(@onclick,"/admin/car/edit")]';

    public function testAMemberIsNotOfferedManageCarInTheMenu(): void
    {
        [, $member] = $this->carWithMember();

        $this->client->loginUser($member);
        $crawler = $this->client->request('GET', '/admin/car/show');
        self::assertResponseIsSuccessful();

        self::assertSame(0, $crawler->filterXPath(self::NAV_EDIT_LINK)->count());
    }

    public function testTheAdminIsStillOfferedManageCarInTheMenu(): void
    {
        [$admin] = $this->carWithMember();

        $this->client->loginUser($admin);
        $crawler = $this->client->request('GET', '/admin/car/show');
        self::assertResponseIsSuccessful();

        self::assertSame(1, $crawler->filterXPath(self::NAV_EDIT_LINK)->count());
    }

    public function testAMemberSeesNoEditButtonInTheCarList(): void
    {
        [, $member] = $this->carWithMember();

        $this->client->loginUser($member);
        $crawler = $this->client->request('GET', '/admin/car');
        self::assertResponseIsSuccessful();

        self::assertSame(1, $crawler->filterXPath('//button[contains(@onclick,"/admin/car/show")]')->count());
        self::assertSame(0, $crawler->filterXPath(self::LIST_EDIT_BUTTON)->count());
    }

    public function testTheAdminStillSeesTheEditButtonInTheCarList(): void
    {
        [$admin] = $this->carWithMember();

        $this->client->loginUser($admin);
        $crawler = $this->client->request('GET', '/admin/car');
        self::assertResponseIsSuccessful();

        self::assertSame(1, $crawler->filterXPath(self::LIST_EDIT_BUTTON)->count());
    }

    /** @return array{User, User, Car} an admin in Crew and a member in a group without admin rights */
    private function carWithMember(): array
    {
        $admin = $this->createUser('nav-admin@test.local');
        [$car] = $this->createCarMembership($admin);
        $member = $this->createUser('nav-member@test.local');
        $friends = (new UserType())->setName('Friends')->setPricePerUnit(0.20);
        $car->addUserType($friends);
        $friends->addUser($member);
        $this->em()->persist($friends);
        $this->em()->flush();

        return [$admin, $member, $car];
    }
}
