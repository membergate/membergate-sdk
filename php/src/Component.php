<?php

declare(strict_types=1);

namespace Membergate\Api;

/**
 * The base of the generated component classes (src/Generated): checks a
 * method's arguments against the spec and sends the call.
 */
abstract class Component
{
    /** The API's name for the component, for example "member". */
    public const COMPONENT = '';

    /**
     * API method -> [HTTP method, [[name, in, required, type], ...], [one-of groups]]
     *
     * @var array<string, array{0: string, 1: list<array{0: string, 1: string, 2: bool, 3: string}>, 2: list<list<string>>}>
     */
    public const METHODS = [];

    public function __construct(protected readonly Client $client)
    {
    }

    /**
     * Checks the arguments of one method and sends it.
     *
     * Arguments named in the spec go where the spec says (query or body);
     * any others are sent too, in the query for GET and the body otherwise.
     *
     * @param array<array-key, mixed> $args
     * @throws ArgumentException before sending, when an argument is missing or wrong
     * @throws MembergateException when the API cannot be reached
     */
    protected function invoke(string $method, array $args): Response
    {
        [$http, $spec, $oneOf] = static::METHODS[$method];
        $key = static::COMPONENT . '.' . $method;
        $query = [];
        $body = [];
        $known = [];
        foreach ($spec as [$name, $where, $required, $kind]) {
            $known[strtolower($name)] = $name;
            $value = self::check($kind, $name, $args[$name] ?? null);
            if ($value === null) {
                if ($required) {
                    throw new ArgumentException($key . ' needs ' . $name);
                }
                continue;
            }
            if ($where === 'query') {
                $query[$name] = $value;
            } else {
                $body[$name] = $value;
            }
        }
        foreach ($oneOf as $group) {
            $given = array_filter($group, static fn (string $n): bool => ($args[$n] ?? null) !== null);
            if (count($given) !== 1) {
                throw new ArgumentException($key . ' needs exactly one of ' . implode(', ', $group));
            }
        }
        foreach ($args as $name => $value) {
            $name = (string) $name;
            $low = strtolower($name);
            if (isset($known[$low])) {
                if ($known[$low] !== $name) {
                    throw new ArgumentException($key . ': ' . $name . ' is given twice');
                }
                continue;
            }
            if ($http === 'GET') {
                $query[$name] = $value;
            } else {
                $body[$name] = $value;
            }
        }
        return $this->client->request($http, static::COMPONENT, $method, $query, $body);
    }

    /**
     * A value checked against its type in the spec (null: not given).
     *
     * @throws ArgumentException
     */
    public static function check(string $kind, string $name, mixed $value): mixed
    {
        if ($value === null) {
            return null;
        }
        $ok = match ($kind) {
            'integer' => is_int($value) || (is_string($value) && ctype_digit(ltrim(trim($value), '-'))),
            'boolean' => is_bool($value) || (is_string($value) && in_array(strtolower($value), ['true', 'false', 'yes', 'no', '1', '0'], true)),
            'string' => is_string($value) || is_int($value) || is_float($value),
            default => true,
        };
        if (!$ok) {
            $shown = is_scalar($value) ? var_export($value, true) : get_debug_type($value);
            throw new ArgumentException($name . ' should be ' . ($kind === 'integer' ? 'an ' : 'a ') . $kind . ', not ' . $shown);
        }
        return $value;
    }
}
