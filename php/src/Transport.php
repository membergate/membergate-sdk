<?php

declare(strict_types=1);

namespace Membergate\Api;

/**
 * Sends one HTTP request.  The client uses CurlTransport unless it is given
 * another (the "transport" option), which is how the tests run without a
 * network.
 */
interface Transport
{
    /**
     * @param array<string, string> $headers
     * @param ?string $body null for GET
     * @return array{0: int, 1: string} the HTTP status and the answer's text,
     *         whatever the status (a 401 is an answer, not a failure)
     * @throws MembergateException when the site cannot be reached
     */
    public function send(string $httpMethod, string $url, array $headers, ?string $body, float $timeout, bool $verifyTls): array;
}
