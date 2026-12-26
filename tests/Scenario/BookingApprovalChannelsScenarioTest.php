<?php

namespace App\Tests\Scenario;

use App\Entity\Booking;
use App\Entity\Car;
use App\Entity\User;
use App\Entity\UserType;

/** Owner approval through the other doors: CalDAV and the calendar feed (the web form is in BookingApprovalScenarioTest). */
final class BookingApprovalChannelsScenarioTest extends ScenarioTestCase
{
    private const PASSWORD = 'ScenarioPass123!';

    /** @return array{0: User, 1: User, 2: Car} */
    private function approvalCar(): array
    {
        $owner = $this->createUser('owner@test.local', name: 'Owner');
        [$car] = $this->createCarMembership($owner);
        $member = $this->createUser('member@test.local', name: 'Member');
        $group = new UserType();
        $car->addUserType($group);
        $group->setName('Friends');
        $group->setPricePerUnit(0.30);
        $group->setAdmin(false);
        $group->addUser($member);
        $this->em()->persist($group);
        $car->setBookingApproval(true);
        $this->em()->flush();

        return [$owner, $member, $car];
    }

    private function booking(Car $car, User $user, string $status, string $from, string $to): Booking
    {
        $b = new Booking();
        $b->setCar($car);
        $b->setUser($user);
        $b->setEditor($user);
        $b->setStatus($status);
        $b->setTitle('Existing');
        $b->setStartDate(new \DateTime($from));
        $b->setEndDate(new \DateTime($to));
        $this->em()->persist($b);
        $this->em()->flush();

        return $b;
    }

    private function calDavPut(string $email, Car $car, string $uri, string $from, string $to): int
    {
        $d1 = (new \DateTimeImmutable($from))->format('Ymd');
        $d2 = (new \DateTimeImmutable($to))->format('Ymd');
        $ics = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//test//EN\r\nBEGIN:VEVENT\r\nUID:{$uri}\r\nDTSTAMP:20270101T080000Z\r\nDTSTART;VALUE=DATE:{$d1}\r\nDTEND;VALUE=DATE:{$d2}\r\nSUMMARY:Test\r\nSTATUS:CONFIRMED\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        $path = '/caldav/calendars/'.rawurlencode($email).'/car-'.$car->getId().'/'.$uri.'.ics';
        $headers = ['HTTP_AUTHORIZATION' => 'Basic '.base64_encode($email.':'.self::PASSWORD)];
        $this->client->request('PUT', $path, [], [], $headers + ['CONTENT_TYPE' => 'text/calendar'], $ics);

        return $this->client->getResponse()->getStatusCode();
    }

    public function testCalDavMemberBookingBecomesARequestEvenIfTheClientSaysConfirmed(): void
    {
        [, , $car] = $this->approvalCar();

        self::assertSame(201, $this->calDavPut('member@test.local', $car, 'mine', '+30 days', '+31 days'));
        $this->em()->clear();
        self::assertSame('requested', $this->em()->getRepository(Booking::class)->findOneBy([])->getStatus());
    }

    public function testCalDavAdminBookingIsApprovedAtOnce(): void
    {
        [, , $car] = $this->approvalCar();

        self::assertSame(201, $this->calDavPut('owner@test.local', $car, 'owners', '+30 days', '+31 days'));
        $this->em()->clear();
        self::assertSame('fixed', $this->em()->getRepository(Booking::class)->findOneBy([])->getStatus());
    }

    public function testCalDavSecondRequestOnTheSameSlotIsRefused(): void
    {
        [$owner, , $car] = $this->approvalCar();
        $this->booking($car, $owner, 'requested', '+30 days 00:00:00', '+30 days 23:59:59');

        self::assertSame(403, $this->calDavPut('member@test.local', $car, 'clash', '+30 days', '+31 days'));
        self::assertSame(201, $this->calDavPut('member@test.local', $car, 'free', '+32 days', '+33 days'));
    }

    public function testDeclinedAndMaybeDoNotBlockTheSlot(): void
    {
        [$owner, , $car] = $this->approvalCar();
        $this->booking($car, $owner, 'declined', '+30 days 00:00:00', '+30 days 23:59:59');
        $this->booking($car, $owner, 'maybe', '+32 days 00:00:00', '+32 days 23:59:59');

        self::assertSame(201, $this->calDavPut('member@test.local', $car, 'a', '+30 days', '+31 days'));
        self::assertSame(201, $this->calDavPut('member@test.local', $car, 'b', '+32 days', '+33 days'));
    }

    public function testWithoutApprovalOverlapsStillOnlyWarn(): void
    {
        [$owner, , $car] = $this->approvalCar();
        $car->setBookingApproval(false);
        $this->em()->flush();
        $this->booking($car, $owner, 'fixed', '+30 days 00:00:00', '+30 days 23:59:59');

        self::assertSame(201, $this->calDavPut('member@test.local', $car, 'overlap', '+30 days', '+31 days'));
    }

    public function testCalendarFeedShowsRequestsAsTentativeAndHidesDeclined(): void
    {
        [$owner, $member, $car] = $this->approvalCar();
        $this->booking($car, $member, 'requested', '+10 days 10:00', '+10 days 12:00');
        $this->booking($car, $member, 'declined', '+12 days 10:00', '+12 days 12:00');
        $this->client->loginUser($owner);

        $from = (new \DateTimeImmutable('first day of this month -1 month'))->format('Y-m-d');
        $to = (new \DateTimeImmutable('last day of next month +1 month'))->format('Y-m-d');
        $this->client->request('GET', '/fc-load-events?start='.$from.'&end='.$to.'&timeZone=UTC');
        $events = json_decode((string) $this->client->getResponse()->getContent(), true);

        self::assertCount(1, $events);
        self::assertContains('booking-tentative', $events[0]['classNames'] ?? []);
    }

    public function testCalDavFeedOmitsDeclinedRequests(): void
    {
        [$owner, $member, $car] = $this->approvalCar();
        $declined = $this->booking($car, $member, 'declined', '+12 days 00:00:00', '+12 days 23:59:59');

        $path = '/caldav/calendars/'.rawurlencode('owner@test.local').'/car-'.$car->getId().'/booking-'.$declined->getId().'.ics';
        $this->client->request('GET', $path, [], [], ['HTTP_AUTHORIZATION' => 'Basic '.base64_encode('owner@test.local:'.self::PASSWORD)]);

        self::assertResponseStatusCodeSame(404);
    }
}
