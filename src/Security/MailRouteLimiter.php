<?php

namespace App\Security;

use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\RateLimiter\RateLimiterFactory;

/**
 * Caps the routes that send mail to an address a stranger typed: sign-up, resend verification
 * and password reset. Two buckets: per client IP (shared across the three routes) and per
 * target address (so one inbox cannot be flooded from many IPs). Both must have room.
 */
final class MailRouteLimiter
{
    public function __construct(
        private readonly RateLimiterFactory $mailIpLimiter,
        private readonly RateLimiterFactory $mailAddressLimiter,
    ) {
    }

    public function accept(Request $request, string $email): bool
    {
        $ipOk = $this->mailIpLimiter->create((string) ($request->getClientIp() ?? 'unknown'))->consume()->isAccepted();
        // consume both buckets every time, so a refused address still counts against the IP
        $addressOk = $this->mailAddressLimiter->create(hash('sha256', strtolower(trim($email))))->consume()->isAccepted();

        return $ipOk && $addressOk;
    }
}
