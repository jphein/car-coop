<?php

namespace App\Service;

use App\Entity\Booking;
use App\Message\Event\BookingAddedEvent;
use App\Message\Event\BookingDeletedEvent;
use App\Message\Event\BookingUpdatedEvent;
use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Messenger\MessageBusInterface;

class BookingService
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly MessageBusInterface $messageBus,
    ) {}

    /**
     * Owner approval: with the car's switch on, what a non-admin books or edits is a request, whatever status they
     * sent. Admins book as they choose. Decisions (approve, decline) do not come through here.
     */
    public function applyApprovalRule(Booking $booking): void
    {
        $car = $booking->getCar();
        $actor = $booking->getEditor();
        if ($car?->isBookingApproval() && $actor instanceof User && !$car->isAdminUser($actor)) {
            $booking->setStatus('requested');
            $booking->setDecisionNote(null);
        }
    }

    public function createBooking(Booking $booking): void
    {
        $this->applyApprovalRule($booking);
        $this->em->persist($booking);
        $this->em->flush();
        $this->messageBus->dispatch(new BookingAddedEvent($booking->getId()));
    }

    public function updateBooking(Booking $booking): void
    {
        $this->applyApprovalRule($booking);
        $this->em->persist($booking);
        $this->em->flush();
        $this->messageBus->dispatch(new BookingUpdatedEvent($booking->getId()));
    }

    public function deleteBooking(Booking $booking): void
    {
        $event = BookingDeletedEvent::fromBooking($booking);

        $this->em->remove($booking);
        $this->em->flush();
        $this->messageBus->dispatch($event);
    }
}
