<?php

declare(strict_types=1);

namespace Membergate\Api;

use Membergate\Api\Generated\Components;

/**
 * A client for one Membergate site's API.
 *
 *     $mg = new Client('https://www.example.com', 'PUBLIC KEY', 'SECRET KEY');
 *     $r = $mg->member->validateMemberLogin(['userid' => 'jdoe', 'password' => '...']);
 *     if ($r->ok) {
 *         echo $r->data['member_number'];
 *     } else {
 *         echo $r->status, '/', $r->subcode, ' ', $r->message;
 *     }
 *
 * Every call returns a Response.  An answer from the API - including a
 * refusal such as 401 for a wrong password - is a Response with ok false;
 * only a failure to reach the API, or an answer that is not the API's,
 * throws MembergateException.
 */
final class Client
{
    use Components;

    public const VERSION = '1.0.0';

    public readonly string $siteUrl;
    public readonly string $endpoint;
    public readonly string $publicKey;
    private readonly string $secretKey;
    private readonly float $timeout;
    private readonly bool $verifyTls;
    private readonly bool $nonce;
    private readonly Transport $transport;

    /**
     * @param string $siteUrl the site, for example https://www.example.com (https only)
     * @param array{timeout?: int|float, verifyTls?: bool, nonce?: bool, transport?: Transport} $options
     *        timeout in seconds (default 30); verifyTls (default true); nonce:
     *        add a random mgnonce to every call (default true); transport:
     *        what sends the request (default CurlTransport)
     * @throws ArgumentException when the site is not an https URL
     */
    public function __construct(string $siteUrl, string $publicKey, string $secretKey, array $options = [])
    {
        $siteUrl = rtrim($siteUrl, '/');
        if (strncasecmp($siteUrl, 'https://', 8) !== 0) {
            throw new ArgumentException('The API only answers over https.');
        }
        self::checkHeader('publicKey', $publicKey);
        $this->siteUrl = $siteUrl;
        $this->endpoint = $siteUrl . '/api/request.cfm';
        $this->publicKey = $publicKey;
        $this->secretKey = $secretKey;
        $this->timeout = (float) ($options['timeout'] ?? 30);
        $this->verifyTls = (bool) ($options['verifyTls'] ?? true);
        $this->nonce = (bool) ($options['nonce'] ?? true);
        $this->transport = $options['transport'] ?? new CurlTransport();
        $this->attachComponents();
    }

    /** Keeps the secret key out of var_dump() and print_r(). */
    public function __debugInfo(): array
    {
        return ['siteUrl' => $this->siteUrl, 'publicKey' => $this->publicKey];
    }

    /**
     * One signed call.  Values are converted with Signing::toWire.
     *
     * @param string $httpMethod GET, POST or PATCH
     * @param array<array-key, mixed> $query
     * @param array<array-key, mixed> $body
     * @param ?string $timestamp the signing time (default now), YYYY-MM-DDTHH:MM:SS UTC
     * @param ?string $nonce the mgnonce value (default random; "" for none)
     * @throws ArgumentException before sending, for arguments that cannot be sent
     * @throws MembergateException when the API cannot be reached or the answer is not the API's
     */
    public function request(string $httpMethod, string $component, string $apiMethod, array $query = [], array $body = [], ?string $timestamp = null, ?string $nonce = null): Response
    {
        $httpMethod = strtoupper($httpMethod);
        if (!in_array($httpMethod, ['GET', 'POST', 'PATCH'], true)) {
            throw new ArgumentException('The API takes GET, POST and PATCH only.');
        }
        self::checkHeader('component', $component);
        self::checkHeader('apiMethod', $apiMethod);
        $q = Signing::valuesToWire($query);
        $b = Signing::valuesToWire($body);
        if ($httpMethod === 'GET' && $b) {
            throw new ArgumentException('A GET call has no body; send its arguments in the query.');
        }
        // Every signature is accepted once, and the timestamp is to the second:
        // a random value in the query makes two identical calls in the same
        // second two different requests.  The API ignores it.
        foreach (array_merge(array_keys($q), array_keys($b)) as $name) {
            if (strtolower((string) $name) === 'mgnonce') {
                throw new ArgumentException('"mgnonce" is the SDK\'s own argument.');
            }
        }
        if ($nonce === null && $this->nonce) {
            $nonce = bin2hex(random_bytes(8));
        }
        if ($nonce !== null && $nonce !== '') {
            $q['mgnonce'] = $nonce;
        }
        [$qs, $qEncoded] = Signing::encodeQuery($q);
        $ts = $timestamp ?? Signing::timestamp();
        self::checkHeader('timestamp', $ts);
        $signature = Signing::sign($this->secretKey, $ts, $httpMethod, $component, $apiMethod,
            Signing::canonical($qEncoded), Signing::canonical($b));
        $headers = [
            'publickey' => $this->publicKey,
            'timestamp' => $ts,
            'component' => $component,
            'method' => $apiMethod,
            'signature' => $signature,
            'Accept' => 'application/json',
            'User-Agent' => 'membergate-api-php/' . self::VERSION,
        ];
        $data = null;
        if ($httpMethod !== 'GET') {
            $data = Signing::bodyJson($b);
            $headers['Content-Type'] = 'application/json; charset=utf-8';
        }
        $url = $this->endpoint . ($qs !== '' ? '?' . $qs : '');
        [$status, $text] = $this->transport->send($httpMethod, $url, $headers, $data, $this->timeout, $this->verifyTls);
        return Response::parse($status, $text);
    }

    /**
     * A PKCE pair for hosted sign-in (RFC 7636, S256).
     *
     * @return array{0: string, 1: string} [code verifier, code challenge]
     */
    public static function pkcePair(): array
    {
        $verifier = self::base64Url(random_bytes(48));
        $challenge = self::base64Url(hash('sha256', $verifier, true));
        return [$verifier, $challenge];
    }

    /**
     * Where to send a member for hosted sign-in; exchange the code that comes
     * back with $mg->member->exchangeSignInCode().
     */
    public static function signInUrl(string $siteUrl, string $appId, string $returnUrl, string $state, ?string $codeChallenge = null): string
    {
        $params = ['app' => $appId, 'return' => $returnUrl, 'state' => $state];
        if ($codeChallenge !== null && $codeChallenge !== '') {
            $params['code_challenge'] = $codeChallenge;
            $params['code_challenge_method'] = 'S256';
        }
        $pairs = [];
        foreach ($params as $k => $v) {
            $pairs[] = $k . '=' . str_replace('%20', '+', rawurlencode($v));
        }
        return rtrim($siteUrl, '/') . '/members/connect.cfm?' . implode('&', $pairs);
    }

    private static function base64Url(string $bytes): string
    {
        return rtrim(strtr(base64_encode($bytes), '+/', '-_'), '=');
    }

    private static function checkHeader(string $what, string $value): void
    {
        if (preg_match('/[\r\n\0]/', $value)) {
            throw new ArgumentException($what . ' may not contain line breaks.');
        }
    }
}
