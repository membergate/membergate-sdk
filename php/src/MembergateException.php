<?php

declare(strict_types=1);

namespace Membergate\Api;

/**
 * The API could not be reached, or answered with something that is not the
 * API's JSON.  A refusal from the API is not an exception: it is a Response
 * with ok set to false.
 */
class MembergateException extends \RuntimeException
{
    /**
     * @param ?int $httpStatus the HTTP status, when there was an answer
     * @param ?string $body the answer's text, when there was one
     */
    public function __construct(
        string $message,
        public readonly ?int $httpStatus = null,
        public readonly ?string $body = null,
        ?\Throwable $previous = null,
    ) {
        parent::__construct($message, 0, $previous);
    }
}
