<?php

namespace App\EventSubscriber;

use Symfony\Component\DependencyInjection\Attribute\Autowire;
use Symfony\Component\EventDispatcher\EventSubscriberInterface;
use Symfony\Component\HttpKernel\Event\RequestEvent;
use Symfony\Component\HttpKernel\Exception\NotFoundHttpException;
use Symfony\Component\HttpKernel\KernelEvents;

/**
 * With APP_BOOKINGS_ENABLED=0 the booking calendar does not exist: its pages, the calendar feed,
 * the API resource and the CalDAV endpoint answer 404. Runs before routing and security.
 */
class BookingsSwitchSubscriber implements EventSubscriberInterface
{
    // A prefix match on the decoded path, ignoring case: no delimiter needed, so suffixes (".json", a trailing dot) are covered too.
    private const PATH = '#^/(?:[a-z]{2}(?:-[a-z]{2})?/)?(?:admin/booking|fc-load-events|api/bookings|caldav|\.well-known/caldav)#i';

    public function __construct(#[Autowire('%app.bookings_enabled%')] private readonly bool $bookingsEnabled)
    {
    }

    public static function getSubscribedEvents(): array
    {
        return [KernelEvents::REQUEST => ['onRequest', 64]];
    }

    public function onRequest(RequestEvent $event): void
    {
        if ($this->bookingsEnabled || !$event->isMainRequest()) {
            return;
        }
        // the router matches the URL-decoded path, so the guard must as well (/%61pi/bookings)
        if (preg_match(self::PATH, rawurldecode($event->getRequest()->getPathInfo()))) {
            throw new NotFoundHttpException();
        }
    }
}
