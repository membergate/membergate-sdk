<?php

declare(strict_types=1);

namespace Membergate\Api;

/**
 * Request signing for the Membergate API.
 *
 * The server (cfcs/api/apisign.cfc) rebuilds each request in a canonical
 * form and signs it the same way; these functions must match it byte for
 * byte.  SDK/spec/signing-vectors.json holds cases worked out by the server
 * itself, and tests/run.php checks every one.
 *
 * The rules, in short:
 *
 *  - Every argument travels as a string.  valuesToWire() does the
 *    converting: booleans become "true"/"false", numbers their decimal form,
 *    arrays and objects a compact JSON string; null is left out.  (The
 *    server turns a JSON true into "YES" and re-orders nested objects when
 *    it builds its canonical form, so anything but a string cannot be signed
 *    reliably.)
 *  - Names must be unique ignoring case (the server's structs ignore case)
 *    and made of letters, digits, "_", "-" and ".".
 *  - Canonical form: {"name":"value",...} - names sorted by their lower-case
 *    form, values exactly as sent (no escaping), or {} when there are none.
 *    The query string's values are signed as they appear in the URL, that
 *    is percent-encoded; the body's as they are once the JSON is read.
 *  - Signing key: HMAC-SHA256 chained over timestamp, HTTP method, component
 *    and API method, starting from "MGAPI" + secret key.  Each step's key is
 *    the previous step's upper-case hex digest, used as text.
 *  - String to sign: HMACSHA256, timestamp, HTTP method, component, API
 *    method, SHA-256 of the canonical query, SHA-256 of the canonical body -
 *    joined with "\n".  Digests are upper-case hex.
 *
 * Strings are taken to be UTF-8; a value that is not valid UTF-8 is refused.
 */
final class Signing
{
    public const ALGORITHM = 'HMACSHA256';

    private const NAME = '/^[A-Za-z0-9_.\-]+$/';

    /** Flags that make json_encode() write what Python's json.dumps(ensure_ascii=False, separators=(',', ':')) writes. */
    public const JSON_FLAGS = JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_LINE_TERMINATORS
        | JSON_PRESERVE_ZERO_FRACTION | JSON_THROW_ON_ERROR;

    private function __construct()
    {
    }

    /**
     * One argument value as the string that is sent (null: not sent).
     *
     * @throws ArgumentException for a value that cannot be sent
     */
    public static function toWire(mixed $value): ?string
    {
        if ($value === null) {
            return null;
        }
        if (is_bool($value)) {
            return $value ? 'true' : 'false';
        }
        if (is_int($value)) {
            return (string) $value;
        }
        if (is_float($value)) {
            return self::floatToWire($value);
        }
        if (is_string($value)) {
            self::checkUtf8($value);
            return $value;
        }
        if (is_array($value) || $value instanceof \stdClass || $value instanceof \JsonSerializable) {
            return self::jsonEncode($value);
        }
        if ($value instanceof \Stringable) {
            $s = (string) $value;
            self::checkUtf8($s);
            return $s;
        }
        throw new ArgumentException('A value of type ' . get_debug_type($value) . ' cannot be sent.');
    }

    /**
     * [name => value] -> [name => string], checking the names.
     *
     * @param array<array-key, mixed> $args
     * @return array<string, string>
     * @throws ArgumentException
     */
    public static function valuesToWire(array $args): array
    {
        $out = [];
        $seen = [];
        foreach ($args as $name => $value) {
            $name = (string) $name;
            if (!preg_match(self::NAME, $name)) {
                throw new ArgumentException('Argument names may use letters, digits, "_", "-" and "." only: ' . json_encode($name, JSON_INVALID_UTF8_SUBSTITUTE));
            }
            $low = strtolower($name);
            if (isset($seen[$low])) {
                throw new ArgumentException('Arguments "' . $seen[$low] . '" and "' . $name . '" differ only in case; the API treats them as one.');
            }
            $seen[$low] = $name;
            $wire = self::toWire($value);
            if ($wire !== null) {
                $out[$name] = $wire;
            }
        }
        return $out;
    }

    /**
     * Names sorted by their lower-case form.
     *
     * @param list<string> $names
     * @return list<string>
     */
    public static function sortNames(array $names): array
    {
        usort($names, static fn (string $a, string $b): int => strcmp(strtolower($a), strtolower($b)));
        return $names;
    }

    /**
     * The server's canonical form of a set of fields (already strings).
     *
     * @param array<string, string> $fields
     */
    public static function canonical(array $fields): string
    {
        if (!$fields) {
            return '{}';
        }
        $parts = [];
        foreach (self::sortNames(array_map('strval', array_keys($fields))) as $k) {
            $parts[] = '"' . $k . '":"' . $fields[$k] . '"';
        }
        return '{' . implode(',', $parts) . '}';
    }

    /** RFC 3986 percent-encoding: A-Z a-z 0-9 - . _ ~ stay, all else is %XX of UTF-8. */
    public static function encodeComponent(string $value): string
    {
        return rawurlencode($value);
    }

    /**
     * [query string, [name => encoded value]] - the second is what is signed.
     *
     * @param array<string, string> $fields
     * @return array{0: string, 1: array<string, string>}
     */
    public static function encodeQuery(array $fields): array
    {
        $encoded = [];
        foreach ($fields as $k => $v) {
            $encoded[(string) $k] = self::encodeComponent($v);
        }
        $pairs = [];
        foreach (self::sortNames(array_map('strval', array_keys($encoded))) as $k) {
            $pairs[] = $k . '=' . $encoded[$k];
        }
        return [implode('&', $pairs), $encoded];
    }

    /**
     * The body as sent: a compact JSON object of the (string) values.
     *
     * @param array<string, string> $fields
     */
    public static function bodyJson(array $fields): string
    {
        return $fields ? self::jsonEncode((object) $fields) : '{}';
    }

    public static function sha256Hex(string $text): string
    {
        return strtoupper(hash('sha256', $text));
    }

    public static function hmacHex(string $key, string $message): string
    {
        return strtoupper(hash_hmac('sha256', $message, $key));
    }

    /** UTC, to the second: 2026-11-27T14:05:09 */
    public static function timestamp(?\DateTimeInterface $now = null): string
    {
        $now = $now ? \DateTimeImmutable::createFromInterface($now) : new \DateTimeImmutable('now');
        return $now->setTimezone(new \DateTimeZone('UTC'))->format('Y-m-d\TH:i:s');
    }

    public static function signingKey(string $secretKey, string $ts, string $httpMethod, string $component, string $apiMethod): string
    {
        $key = 'MGAPI' . $secretKey;
        foreach ([$ts, strtoupper($httpMethod), $component, $apiMethod] as $part) {
            $key = self::hmacHex($key, $part);
        }
        return $key;
    }

    public static function stringToSign(string $ts, string $httpMethod, string $component, string $apiMethod, string $canonicalQuery, string $canonicalBody): string
    {
        return implode("\n", [self::ALGORITHM, $ts, strtoupper($httpMethod), $component, $apiMethod,
            self::sha256Hex($canonicalQuery), self::sha256Hex($canonicalBody)]);
    }

    public static function sign(string $secretKey, string $ts, string $httpMethod, string $component, string $apiMethod, string $canonicalQuery, string $canonicalBody): string
    {
        $key = self::signingKey($secretKey, $ts, $httpMethod, $component, $apiMethod);
        return self::hmacHex($key, self::stringToSign($ts, $httpMethod, $component, $apiMethod, $canonicalQuery, $canonicalBody));
    }

    /** Compact JSON, as Python's json.dumps(value, ensure_ascii=False, separators=(',', ':')) writes it. */
    public static function jsonEncode(mixed $value): string
    {
        try {
            return json_encode($value, self::JSON_FLAGS);
        } catch (\JsonException $e) {
            throw new ArgumentException('A value could not be sent as JSON: ' . $e->getMessage(), 0, $e);
        }
    }

    /**
     * A float as Python's str() writes it; whole numbers without ".0" (so
     * 2.0 is "2"), as the Python SDK sends them.
     */
    public static function floatToWire(float $f): string
    {
        if (is_nan($f)) {
            return 'nan';
        }
        if (is_infinite($f)) {
            return $f > 0 ? 'inf' : '-inf';
        }
        if (floor($f) === $f) {
            if (abs($f) < 9.0E18) {
                return (string) (int) $f;
            }
            return sprintf('%.0f', $f);
        }
        // The shortest digits that read back as the same float.
        $s = '';
        for ($p = 0; $p <= 17; $p++) {
            $s = sprintf('%.' . $p . 'e', $f);
            if ((float) str_replace(',', '.', $s) === $f) {
                break;
            }
        }
        if (!preg_match('/^(-?)(\d)[.,]?(\d*)e([+-]?\d+)$/', $s, $m)) {
            return (string) $f;
        }
        $sign = $m[1];
        $digits = rtrim($m[2] . $m[3], '0');
        $exp = (int) $m[4];
        if ($digits === '') {
            $digits = '0';
        }
        if ($exp < -4 || $exp >= 16) {
            $mant = $digits[0] . (strlen($digits) > 1 ? '.' . substr($digits, 1) : '');
            return $sign . $mant . 'e' . ($exp < 0 ? '-' : '+') . str_pad((string) abs($exp), 2, '0', STR_PAD_LEFT);
        }
        $point = $exp + 1;
        if ($point <= 0) {
            return $sign . '0.' . str_repeat('0', -$point) . $digits;
        }
        if ($point >= strlen($digits)) {
            return $sign . $digits . str_repeat('0', $point - strlen($digits)) . '.0';
        }
        return $sign . substr($digits, 0, $point) . '.' . substr($digits, $point);
    }

    private static function checkUtf8(string $s): void
    {
        if (preg_match('//u', $s) !== 1) {
            throw new ArgumentException('Values must be UTF-8 text.');
        }
    }
}
