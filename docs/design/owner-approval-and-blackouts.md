# Owner approval and blackout dates: design note

Status: **proposal, nothing built** (2026-12-15). Mockup: `mockup-owner-approval.html` next to this file
(`?theme=dark|light`, any width; screenshots in `shots/`: 390 and 1200 px, dark and light).

## Why

car-coop is per-car: a member adds a car and becomes its admin ("Crew"), then invites people. Today every member
books straight away (`Booking.status` is only `fixed` or `maybe`) and an owner has no way to say "not that week".
For cars shared with people the owner does not know well (a neighbourhood or community car share) the owner needs two
small controls, both **off by default** so existing cars behave exactly as before:

1. **Owner approval**: a member *requests* a slot, an admin approves or declines it.
2. **Blackout dates**: the owner marks periods the car cannot be booked.

Not in scope: a pool of cars shared by one group (phase 2), per-booking prices, payments.

## 1. Owner approval

**Car setting** `Car.bookingApproval` (bool, default false): "New bookings need an admin's approval".

**Booking status** gains `requested` and `declined` next to `fixed` and `maybe`.
- Switch off: nothing changes.
- Switch on: a booking created by a non-admin member starts as `requested`; one created by an admin is `fixed` (no
  self-approval step for the owner).
- `requested` bookings **block the slot, with a check of their own**. Today overlaps only WARN (`BookingAdminController`
  flashes `booking.overlap.flash` and saves anyway; CalDAV and the API do not check at all), so nothing blocks yet. New
  class constraint `BookingSlotFree` (groups `booking:create`, `booking:update`, same shape as `BookingNotInBlackout`):
  with approval on, a booking by a non-admin is refused when `BookingRepository::findOverlappingBookings` returns a
  `requested` or `fixed` booking (`maybe` and `declined` do not block). It runs for the web form, `/api/bookings` and
  CalDAV, so two people cannot both request the same time by any route. Admins are exempt (as with blackouts) and
  keep the existing warning. A declined booking stops blocking. With approval off the check is skipped, so today's
  warn-only behaviour is unchanged.
- An admin sees a "Requests" list on the booking page with Approve and Decline (decline takes an optional note).
  Approve sets `fixed`; Decline sets `declined` and stores the note in a new nullable `Booking.decisionNote`.
- Members see their own requests with state ("Waiting for approval", "Approved", "Declined: <note>").
- Mail: the existing booking notification path (`BookingAddedEvent` etc.) tells admins about a new request and the
  requester about the decision. No new mail infrastructure.
- Calendar and CalDAV feed: `requested` shows as tentative (reuse `maybe` styling and `STATUS:TENTATIVE`), `declined`
  is hidden everywhere except the requester's own list.
- Editing a `fixed` booking as a non-admin with approval on sends it back to `requested` (so approval cannot be
  bypassed by edit); cost rules are untouched because costs are driven by trips, not bookings.

**Data**: migration adds `car.booking_approval BOOLEAN NOT NULL DEFAULT 0` and `booking.decision_note VARCHAR(255) NULL`.
`status` is already a string column, so the new values need only the `Assert\Choice` list.

**API Platform**: `status` stays writable by admins only for the decision values; a non-admin POST with
`approval` on ignores any submitted status and gets `requested`.

## 2. Blackout dates

New entity `CarBlackout` (`id`, `car`, `startDate`, `endDate`, `reason` nullable): "the car is not available".
- Admin-only CRUD under the car settings ("Not available" section), listed by date.
- A blackout overlapping a *new or edited* booking is a validation error (built: `BookingNotInBlackout`, PR 109) ("The car is not available then: <reason>"). Existing bookings are not touched; the
  admin is shown the clash count when saving a blackout and decides.
- Shown on the calendar as a hatched band.
- Admins may book through a blackout (the owner's own use); members may not.

**Data**: table `car_blackout` (FK car, cascade delete). No change to `booking`.

## Upstream first

Both changes are generic and default-off. Plan: open an upstream issue with this note and the mockup, ask the maintainer
which of the two they want (approval is the larger one), then one PR each: blackout dates first (smaller, no state
machine), approval second. Nothing TechPorch-specific, no branding. The fork only carries them until upstream merges.

## Tests (red first)

- Approval off: bookings unchanged (existing `BookingOverlap` and `BookingEdit` scenarios stay green).
- On: member request is `requested`; admin booking is `fixed`; a second request on the slot is refused on web, API and CalDAV (red first: today it saves); decline frees it;
  a non-admin cannot approve (also through `/api/bookings` and CalDAV); edit by a member returns to `requested`.
- Blackout: new or edited booking inside it is refused for a member, allowed for an admin; deleting the car deletes it.

## Open questions for the maintainers / JP

1. Should declines carry a reason shown to the requester (proposed: optional note)?
2. Should approval apply per user group (e.g. "Crew" never needs approval, "Occasional" always does)? Proposed v1:
   per car, admins exempt. `UserType` already exists, so per-group is a small follow-up.
3. Blackout recurrence (weekly)? Proposed v1: none; repeat by adding periods.
