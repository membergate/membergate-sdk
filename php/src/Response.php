<?php

declare(strict_types=1);

namespace Membergate\Api;

/**
 * The API's answer to one call.  A refusal (for example 401/101 for a wrong
 * password) is a Response with ok set to false.
 */
final class Response
{
    /**
     * @param bool $ok true when the API did what was asked
     * @param int $status the API's status code
     * @param ?int $subcode the API's sub code
     * @param string $message the API's message
     * @param mixed $data the answer's data (arrays; JSON text is decoded)
     * @param int $httpStatus the HTTP status
     * @param array<string, mixed> $raw the whole answer
     */
    public function __construct(
        public readonly bool $ok,
        public readonly int $status,
        public readonly ?int $subcode,
        public readonly string $message,
        public readonly mixed $data,
        public readonly int $httpStatus,
        public readonly array $raw = [],
    ) {
    }

    /**
     * Reads an answer.
     *
     * @throws MembergateException when the answer is not the API's JSON
     */
    public static function parse(int $httpStatus, string $text): self
    {
        $body = null;
        if (str_starts_with(ltrim($text), '{')) {
            try {
                $body = json_decode($text, true, 512, JSON_BIGINT_AS_STRING | JSON_THROW_ON_ERROR);
            } catch (\JsonException) {
                $body = null;
            }
        }
        if (!is_array($body)) {
            throw new MembergateException('The answer was not the API\'s JSON (HTTP ' . $httpStatus . ').', $httpStatus, $text);
        }
        $low = [];
        foreach ($body as $k => $v) {
            $low[strtolower((string) $k)] = $v;
        }
        if (!array_key_exists('statuscode', $low) && !array_key_exists('error', $low)) {
            throw new MembergateException('The answer was not the API\'s JSON (HTTP ' . $httpStatus . ').', $httpStatus, $text);
        }
        $data = $low['data'] ?? null;
        if (is_string($data) && ($data[0] ?? '') !== '' && str_contains('[{', $data[0])) {
            try {
                $data = json_decode($data, true, 512, JSON_BIGINT_AS_STRING | JSON_THROW_ON_ERROR);
            } catch (\JsonException) {
                // Text that only looks like JSON stays as it came.
            }
        }
        $status = self::intOrNull($low['statuscode'] ?? null) ?: $httpStatus;
        $error = $low['error'] ?? null;
        if (is_string($error)) {
            $error = in_array(strtolower(trim($error)), ['true', 'yes', '1'], true);
        }
        $ok = $error !== null ? !$error : ($status >= 200 && $status < 300);
        $message = $low['message'] ?? '';
        if (is_array($message)) {
            $message = json_encode($message) ?: '';
        } elseif (is_bool($message)) {
            $message = $message ? 'true' : '';
        }
        return new self((bool) $ok, $status, self::intOrNull($low['subcode'] ?? null), (string) $message, $data, $httpStatus, $body);
    }

    private static function intOrNull(mixed $v): ?int
    {
        if (is_int($v)) {
            return $v;
        }
        if (is_float($v) && is_finite($v)) {
            return (int) $v;
        }
        if (is_bool($v)) {
            return (int) $v;
        }
        if (is_string($v) && preg_match('/^\s*[+-]?\d+\s*$/', $v)) {
            return (int) trim($v);
        }
        return null;
    }
}
