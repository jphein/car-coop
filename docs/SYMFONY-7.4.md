# Symfony 6.4 → 7.4

This is the plan to move the fork from Symfony 6.4 to 7.4 so api-platform can follow its security releases. It was measured on 2026-12-31 against `main` at cc8d8c5 (PHP 8.4.29, PHPUnit 12.5.51, every `symfony/*` at 6.4).

## Why

- From 4.4 on, api-platform/core requires `symfony/* ^7.4 || ^8.0`. Its fixes for GHSA-f4fw-x2vr-6r6w arrive in 4.4.13, and the fork is pinned to `~4.3.23`.
  - Until then, `ApiJsonRootObjectSubscriber` (#49) refuses a JSON write whose root is not an object. The bump lets that local guard go.
- 6.4 gets security fixes until 11/2027, so this is not urgent. But each api-platform advisory the fork cannot take grows the debt.

## What 6.4 reports today

`debug:container --deprecations` after a test-env cache warmup counts 613 deprecations. The Unit suite (173 tests) raises none; its 49 PHPUnit notices are mock notices, not deprecations.

| Count | Source | Whose | What to do |
|---:|---|---|---|
| 466 | `ApiPlatform\Metadata\ApiProperty::getBuiltinTypes()` (deprecated since api-platform/metadata 4.2) | vendor: no call in `src/` or `config/` | Nothing in app code; it goes with the api-platform bump (step 4) |
| 129 | `ApiProperty::withBuiltinTypes()` (same) | vendor | same |
| 1 | serializer `AnnotationLoader` → `AttributeLoader` (since 6.4) | vendor: no annotation setting in `config/` | Goes with the bump; check again after step 3 |
| 14 | Sabre interfaces "might add" return types: `App\CalDAV\CalendarBackend` (7), `PrincipalBackend` (6), `AuthBackend` (1) | app | Add native return types or `@return` (step 2) |
| 1 | `EventSubscriberInterface::getSubscribedEvents()` → `array`, in `App\EventSubscriber\CalendarSubscriber` | app | Add `: array` (step 2) |
| 2 | `DataTransformerInterface::transform()` / `reverseTransform()` → `mixed`, in `App\Form\DataTransformer\EmailToUserTransformer` | app | Added `: mixed` in step 2 (#55); the class was unused and #56 removed it |

So the app's own share is 17 return-type declarations, and every one is safe on 6.4. Not yet measured: deprecations raised only at runtime by the Api and Scenario suites. Step 2 runs them with `SYMFONY_DEPRECATIONS_HELPER=verbose` before it counts as done.

## Bundles

Every bundle at its locked version already allows Symfony 7, so the bump needs no bundle upgrade. Constraints were read from Packagist on 2026-12-31:

| Package | Locked | Symfony constraint at the locked version |
|---|---|---|
| api-platform/core | 4.3.23 | `^6.4.13 \|\| ^7.0 \|\| ^8.0` (4.4+ needs `^7.4`) |
| doctrine/doctrine-bundle | 3.4.2 | `^6.4 \|\| ^7.0 \|\| ^8.0` |
| doctrine/doctrine-migrations-bundle | 3.7.1 | `^5.4 \|\| ^6.0 \|\| ^7.0 \|\| ^8.0` |
| lexik/jwt-authentication-bundle | 3.2.0 | `^6.4\|^7.0\|^8.0` |
| liip/imagine-bundle | 2.20.0 | `…\|^7.4.27\|^8.1.15` |
| nelmio/cors-bundle | 2.6.1 | `… \|\| ^7.0 \|\| ^8.0` |
| sentry/sentry-symfony | 5.18.0 | `… \|\| ^7.0 \|\| ^8.0` |
| symfonycasts/reset-password-bundle | 1.27.0 | `… \| ^7.0 \| ^8.0` |
| symfonycasts/verify-email-bundle | 1.19.0 | `… \| ^7.0 \| ^8.0` |
| tattali/calendar-bundle | 1.3.0 | `^5.4 \|\| ^6.3 \|\| ^7.0` (its 8.x is Symfony 8 only) |
| symfony/monolog-bundle | 3.11.3 | `^6.4 \|\| ^7.0` |
| symfony/ux-chartjs | 2.36.3 | `…\|^7.0\|^8.0` |
| babdev/pagerfanta-bundle | 4.8.0 | `… \|\| ^7.4 \|\| ^8.1` |
| twig/extra-bundle | 3.32.0 | `…\|^7.0\|^8.0` |

tattali/calendar-bundle 1.x ends at Symfony 7, so Symfony 8 will need its 8.x line. That is not part of this plan.

## Steps

Each step is its own PR, and each goes through the full gate (Unit, Api, Scenario) plus a perturbation that turns its rows red.

1. **Measure.** Done: this file.
2. **Clear the app's deprecations on 6.4** (`chore/symfony-6.4-deprecations`).
   - Add the 17 return types above.
   - Run the Api and Scenario suites with `SYMFONY_DEPRECATIONS_HELPER=verbose` and clear anything new that is ours.
   - No version change, so every fix is gated on the version in production.
3. **Bump** (`chore/symfony-7.4`).
   - Set every `symfony/*` constraint and `extra.symfony.require` to `7.4.*`, then run `composer update 'symfony/*' -W`.
   - Update recipes by hand, and only where a config file changed shape.
   - Gates: the full gate, the Playwright suite, and a walk through login, invitation, booking and CalDAV.
4. **api-platform/core `~4.4.13`**, in its own PR.
   - The Api suite and #49's GHSA rows must stay green on api-platform's own refusal.
   - Only then is `ApiJsonRootObjectSubscriber` removed; its rows stay as regression tests.
   - The 595 metadata deprecations should be gone after this step.
5. **Upstream, in parallel.** The major version is the maintainer's call.
   - Step 2's fixes are safe on 6.4 and go upstream as their own PR. That PR asks whether upstream wants 7.4.
   - If upstream stays on 6.4, the fork carries the bump and the next `UPSTREAM-SYNC-<date>.md` records it as fork-only.
6. **Deploy** cars.techporch.org by the deploy checklist:
   - a new image, with migrations on start;
   - a real request through the public hostname;
   - rollback to the previous image tag.

## Risks

- **A serializer or security behaviour change the suites do not cover.** Covered by the Playwright suite, the manual walk, and the Api suite's GHSA rows.
- **Upstream drift.** A 7.4 fork makes every later upstream sync harder, which is why step 5 asks first.
- **Step 3 waits until after the launch window.** The bump does not go out in the same week as a launch deploy.

## How it was measured

- One throwaway `php:8.4-cli-bookworm` container ran `composer install`, `cache:clear`, then `debug:container --deprecations`, then the Unit suite with `--display-deprecations --display-notices`.
- The bundle constraints came from Packagist's p2 metadata, at the version in `composer.lock` and at each package's latest stable release.
