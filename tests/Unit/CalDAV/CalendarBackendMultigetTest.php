<?php

namespace App\Tests\Unit\CalDAV;

use App\CalDAV\AuthBackend;
use App\CalDAV\CalendarBackend;
use App\Entity\Booking;
use App\Entity\Car;
use App\Repository\BookingRepository;
use App\Repository\CarRepository;
use App\Repository\UserRepository;
use App\Service\BookingAvailability;
use App\Service\BookingService;
use Doctrine\ORM\EntityManagerInterface;
use PHPUnit\Framework\TestCase;
use Symfony\Component\Messenger\MessageBusInterface;

/** A CalDAV multiget answers with calendar objects only: a booking that cannot be rendered is left out, as in the full listing. */
final class CalendarBackendMultigetTest extends TestCase
{
    public function testABookingWithoutDatesIsLeftOutOfAMultiget(): void
    {
        $car = $this->createStub(Car::class);
        $car->method('getId')->willReturn(3);

        $dated = $this->booking(7, $car, new \DateTime('2027-01-04 09:00'), new \DateTime('2027-01-04 12:00'));
        $undated = $this->booking(8, $car, null, null);

        $bookings = $this->createStub(BookingRepository::class);
        $bookings->method('find')->willReturnCallback(static fn ($id) => [7 => $dated, 8 => $undated][$id] ?? null);

        $objects = $this->backend($bookings)->getMultipleCalendarObjects(3, ['booking-7.ics', 'booking-8.ics', 'booking-9.ics']);

        self::assertCount(1, $objects);
        self::assertSame('booking-7.ics', $objects[0]['uri']);
    }

    private function booking(int $id, Car $car, ?\DateTime $start, ?\DateTime $end): Booking
    {
        $booking = $this->createStub(Booking::class);
        $booking->method('getId')->willReturn($id);
        $booking->method('getCar')->willReturn($car);
        $booking->method('getStatus')->willReturn('fixed');
        $booking->method('getTitle')->willReturn('Trip '.$id);
        $booking->method('getStartDate')->willReturn($start);
        $booking->method('getEndDate')->willReturn($end);

        return $booking;
    }

    private function backend(BookingRepository $bookings): CalendarBackend
    {
        return new CalendarBackend(
            $this->createStub(EntityManagerInterface::class),
            $bookings,
            $this->createStub(BookingAvailability::class),
            $this->createStub(BookingService::class),
            $this->createStub(CarRepository::class),
            $this->createStub(UserRepository::class),
            $this->createStub(AuthBackend::class),
            $this->createStub(MessageBusInterface::class),
        );
    }
}
