<?php

/**
 * The SDK's tests, without a network or a test framework:
 *
 *     php tests/run.php
 *
 * Every case in SDK/spec/signing-vectors.json (worked out by the server),
 * argument checking, the request the client would send (through a stub
 * transport), reading answers, and the hosted sign-in helpers.
 */

declare(strict_types=1);

require __DIR__ . '/../autoload.php';

use Membergate\Api\ArgumentException;
use Membergate\Api\Client;
use Membergate\Api\MembergateException;
use Membergate\Api\Response;
use Membergate\Api\Signing;
use Membergate\Api\Transport;

final class StubTransport implements Transport
{
    /** @var list<array{method: string, url: string, headers: array<string, string>, body: ?string}> */
    public array $sent = [];

    public function __construct(
        public string $answer = '{"ERROR":false,"STATUSCODE":200,"MESSAGE":"OK","DATA":{"a":1}}',
        public int $status = 200,
    ) {
    }

    public function send(string $httpMethod, string $url, array $headers, ?string $body, float $timeout, bool $verifyTls): array
    {
        $this->sent[] = ['method' => $httpMethod, 'url' => $url, 'headers' => $headers, 'body' => $body];
        return [$this->status, $this->answer];
    }
}

$passed = 0;
$failed = 0;

function test(string $name, callable $fn): void
{
    global $passed, $failed;
    try {
        $fn();
        $passed++;
        echo "PASS $name\n";
    } catch (\Throwable $e) {
        $failed++;
        echo "FAIL $name: " . get_class($e) . ': ' . $e->getMessage() . ' (line ' . $e->getLine() . ")\n";
    }
}

function same(mixed $expected, mixed $actual, string $what = ''): void
{
    if ($expected !== $actual) {
        throw new \RuntimeException(($what ? $what . ': ' : '') . 'expected ' . var_export($expected, true) . ', got ' . var_export($actual, true));
    }
}

function truthy(mixed $v, string $what): void
{
    if (!$v) {
        throw new \RuntimeException($what);
    }
}

function throws(string $class, callable $fn, string $what = ''): void
{
    try {
        $fn();
    } catch (\Throwable $e) {
        if ($e instanceof $class) {
            return;
        }
        throw new \RuntimeException(($what ? $what . ': ' : '') . "expected $class, got " . get_class($e) . ': ' . $e->getMessage());
    }
    throw new \RuntimeException(($what ? $what . ': ' : '') . "expected $class, nothing was thrown");
}

/** @return array{0: Client, 1: StubTransport} */
function client(?StubTransport $t = null): array
{
    $t ??= new StubTransport();
    return [new Client('https://example.com/', 'PUB', 'SECRET', ['transport' => $t]), $t];
}

// ---- Signing vectors ------------------------------------------------------

$vectors = json_decode(
    (string) file_get_contents(__DIR__ . '/../../spec/signing-vectors.json'),
    true, 512, JSON_BIGINT_AS_STRING | JSON_THROW_ON_ERROR
)['vectors'];

test('there are signing vectors', fn () => truthy(count($vectors) >= 11, 'expected at least 11 vectors'));

foreach ($vectors as $v) {
    test('vector: ' . $v['name'], function () use ($v): void {
        $i = $v['input'];
        $e = $v['expected'];
        $q = Signing::valuesToWire($i['query']);
        if ($i['nonce']) {
            $q['mgnonce'] = $i['nonce'];
        }
        $b = Signing::valuesToWire($i['body']);
        same($e['query_wire'], $q, 'query_wire');
        same($e['body_wire'], $b, 'body_wire');
        [$qs, $enc] = Signing::encodeQuery($q);
        same($e['query_string'], $qs, 'query_string');
        if ($e['body_json'] !== '') {
            same($e['body_json'], Signing::bodyJson($b), 'body_json');
        }
        $cq = Signing::canonical($enc);
        $cb = Signing::canonical($b);
        same($e['canonical_query'], $cq, 'canonical_query');
        same($e['canonical_body'], $cb, 'canonical_body');
        same($e['signing_key'], Signing::signingKey($i['secret_key'], $i['timestamp'], $i['http_method'], $i['component'], $i['api_method']), 'signing_key');
        same($e['string_to_sign'], Signing::stringToSign($i['timestamp'], $i['http_method'], $i['component'], $i['api_method'], $cq, $cb), 'string_to_sign');
        same($e['signature'], Signing::sign($i['secret_key'], $i['timestamp'], $i['http_method'], $i['component'], $i['api_method'], $cq, $cb), 'signature');
    });
    test('vector through the client: ' . $v['name'], function () use ($v): void {
        $i = $v['input'];
        $e = $v['expected'];
        $t = new StubTransport();
        $mg = new Client('https://example.com', 'PUB', $i['secret_key'], ['transport' => $t, 'nonce' => false]);
        $mg->request($i['http_method'], $i['component'], $i['api_method'], $i['query'], $i['body'], $i['timestamp'], $i['nonce']);
        $sent = $t->sent[0];
        same($e['signature'], $sent['headers']['signature'], 'signature');
        same('https://example.com/api/request.cfm' . ($e['query_string'] !== '' ? '?' . $e['query_string'] : ''), $sent['url'], 'url');
        same($e['body_json'] === '' ? null : $e['body_json'], $sent['body'], 'body');
    });
}

// ---- Names and values -----------------------------------------------------

test('names that differ only in case are refused', fn () => throws(ArgumentException::class, fn () => Signing::valuesToWire(['Page' => 1, 'page' => 2])));
test('bad names are refused', function (): void {
    foreach (['a b', 'a,b', 'a=b', '', "caf\u{e9}"] as $bad) {
        throws(ArgumentException::class, fn () => Signing::valuesToWire([$bad => 1]), var_export($bad, true));
    }
});
test('null is left out, the empty string is not', fn () => same(['b' => ''], Signing::valuesToWire(['a' => null, 'b' => ''])));
test('values as Python str() writes them', function (): void {
    $cases = [
        [true, 'true'], [false, 'false'], [0, '0'], [-12, '-12'], [1.5, '1.5'], [2.0, '2'], [-0.0, '0'],
        [0.1, '0.1'], [1 / 3, '0.3333333333333333'], [1.5e-5, '1.5e-05'], [1e-5, '1e-05'], [0.0001, '0.0001'],
        [1e20, '100000000000000000000'], [1.5e300, '1500000000000000078757140382806630373056702871662238732373781173267703686983362293679557062620671796065556665749325817265413784853040645863467188277180060474272580801389863705606745350692182135089053429852456199917621678558451461320111979114170213741868888183230085264257173504208294580298189100810240'],
        [123456.789, '123456.789'], [1e16 + 0.5, '10000000000000000'], [2.0 ** 70, '1180591620717411303424'],
        [-1.5e-7, '-1.5e-07'], [5e-324, '5e-324'],
        [12345678901234.5, '12345678901234.5'], ['007', '007'], [[1, 'a', true, null], '[1,"a",true,null]'],
        [['b' => 2, 'a' => [1.0]], '{"b":2,"a":[1.0]}'], [(object) [], '{}'], ['a/b', 'a/b'], ["\u{e9}\u{2028}", "\u{e9}\u{2028}"],
    ];
    foreach ($cases as [$in, $out]) {
        same($out, Signing::toWire($in), var_export($in, true));
    }
});
test('text that is not UTF-8 is refused', fn () => throws(ArgumentException::class, fn () => Signing::toWire("\xff")));
test('a value that cannot be sent is refused', fn () => throws(ArgumentException::class, fn () => Signing::toWire(new \DateTime())));
test('percent-encoding keeps only A-Za-z0-9-._~', fn () => same('a-._~%20%2B%2F%3F%26%3D%25%C3%A9%F0%9F%98%80', Signing::encodeComponent("a-._~ +/?&=%\u{e9}\u{1F600}")));
test('timestamp is UTC to the second', function (): void {
    same('2026-11-27T14:05:09', Signing::timestamp(new \DateTimeImmutable('2026-11-27T09:05:09-05:00')));
    truthy(preg_match('/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$/', Signing::timestamp()) === 1, 'format');
});

// ---- Arguments ------------------------------------------------------------

test('https only', fn () => throws(ArgumentException::class, fn () => new Client('http://example.com', 'P', 'S')));
test('a missing required argument is refused', function (): void {
    [$mg, $t] = client();
    throws(ArgumentException::class, fn () => $mg->member->validateMemberLogin(['userid' => 'x']));
    throws(ArgumentException::class, fn () => $mg->member->validateMemberLogin(['userid' => 'x', 'password' => null]));
    same(0, count($t->sent), 'nothing sent');
});
test('one of a group, exactly', function (): void {
    [$mg] = client();
    throws(ArgumentException::class, fn () => $mg->member->createSignInLink([]));
    throws(ArgumentException::class, fn () => $mg->member->createSignInLink(['member_number' => 1, 'memberuuid' => 'X']));
    same(true, $mg->member->createSignInLink(['member_number' => 1])->ok);
});
test('types are checked', function (): void {
    [$mg] = client();
    throws(ArgumentException::class, fn () => $mg->cfmbb->getThreads(['forumID' => '1', 'page' => 'first']));
    throws(ArgumentException::class, fn () => $mg->cfmbb->getThreads(['forumID' => 1, 'page' => 1.5]));
    throws(ArgumentException::class, fn () => $mg->cfmbb->getThreads(['forumID' => true, 'page' => 1]));
    throws(ArgumentException::class, fn () => $mg->member->validateMemberLogin(['userid' => 'x', 'password' => 'y', 'recordLogin' => 1]));
    throws(ArgumentException::class, fn () => $mg->member->validateMemberLogin(['userid' => true, 'password' => 'y']));
    same(true, $mg->cfmbb->getThreads(['forumID' => '12', 'page' => ' -1 '])->ok);
    same(true, $mg->member->validateMemberLogin(['userid' => 5, 'password' => 1.5, 'recordLogin' => 'No'])->ok);
});
test('an argument given twice ignoring case is refused', function (): void {
    [$mg] = client();
    throws(ArgumentException::class, fn () => $mg->member->validateMemberLogin(['userid' => 'x', 'password' => 'y', 'UserID' => 'z']));
});
test('extra arguments pass through (query for GET, body otherwise)', function (): void {
    [$mg, $t] = client();
    $mg->cfmbb->getThreads(['forumID' => 3, 'page' => 1, 'sort' => 'new']);
    $mg->member->validateMemberLogin(['userid' => 'x', 'password' => 'y', 'extra' => 'e']);
    truthy(str_contains($t->sent[0]['url'], '&sort=new'), 'GET extra in the query: ' . $t->sent[0]['url']);
    same(['userid' => 'x', 'password' => 'y', 'extra' => 'e'], json_decode((string) $t->sent[1]['body'], true));
});
test('mgnonce is the SDK\'s own', function (): void {
    [$mg] = client();
    throws(ArgumentException::class, fn () => $mg->request('GET', 'api', 'validateAPI', ['MGNonce' => '1']));
});
test('only GET, POST and PATCH; GET has no body', function (): void {
    [$mg] = client();
    throws(ArgumentException::class, fn () => $mg->request('DELETE', 'api', 'validateAPI'));
    throws(ArgumentException::class, fn () => $mg->request('GET', 'api', 'validateAPI', [], ['a' => 1]));
});
test('line breaks in headers are refused', function (): void {
    throws(ArgumentException::class, fn () => new Client('https://example.com', "P\r\nX: y", 'S'));
    [$mg] = client();
    throws(ArgumentException::class, fn () => $mg->request('GET', "api\nX", 'validateAPI'));
});

// ---- Sending --------------------------------------------------------------

test('a GET call', function (): void {
    [$mg, $t] = client();
    $r = $mg->cfmbb->getThreads(['forumID' => 3, 'page' => 1]);
    $s = $t->sent[0];
    same('GET', $s['method']);
    truthy(preg_match('#^https://example\.com/api/request\.cfm\?forumID=3&mgnonce=[0-9a-f]{16}&page=1$#', $s['url']) === 1, 'url: ' . $s['url']);
    same(null, $s['body']);
    same(['PUB', 'cfmbb', 'getThreads'], [$s['headers']['publickey'], $s['headers']['component'], $s['headers']['method']]);
    truthy(!isset($s['headers']['Content-Type']), 'no Content-Type on GET');
    truthy($r->ok, 'ok');
    same(['a' => 1], $r->data);
});
test('the signature matches Signing', function (): void {
    [$mg, $t] = client();
    $mg->request('PATCH', 'member', 'updateMemberEmail', ['memberuuid' => 'U-1'], ['email' => 'a@b.c'], '2026-11-27T00:00:00', 'n1');
    $s = $t->sent[0];
    $cq = Signing::canonical(['memberuuid' => 'U-1', 'mgnonce' => 'n1']);
    $cb = Signing::canonical(['email' => 'a@b.c']);
    same(Signing::sign('SECRET', '2026-11-27T00:00:00', 'PATCH', 'member', 'updateMemberEmail', $cq, $cb), $s['headers']['signature']);
    same('2026-11-27T00:00:00', $s['headers']['timestamp']);
    same('{"email":"a@b.c"}', $s['body']);
    same('application/json; charset=utf-8', $s['headers']['Content-Type']);
    same('https://example.com/api/request.cfm?memberuuid=U-1&mgnonce=n1', $s['url']);
});
test('two identical calls get different nonces', function (): void {
    [$mg, $t] = client();
    $mg->api->validateAPI();
    $mg->api->validateAPI();
    truthy($t->sent[0]['url'] !== $t->sent[1]['url'], 'urls differ');
    truthy($t->sent[0]['headers']['signature'] !== $t->sent[1]['headers']['signature'], 'signatures differ');
});
test('the nonce can be turned off', function (): void {
    $t = new StubTransport();
    $mg = new Client('https://example.com', 'P', 'S', ['transport' => $t, 'nonce' => false]);
    $mg->api->validateAPI();
    same('https://example.com/api/request.cfm', $t->sent[0]['url']);
});
test('an empty POST body is {}', function (): void {
    [$mg, $t] = client();
    $mg->request('POST', 'member', 'passwordReset');
    same('{}', $t->sent[0]['body']);
});
test('a json argument is sent as JSON text', function (): void {
    [$mg, $t] = client();
    $mg->lms->answerQuiz(['memberUUID' => 'M', 'courseID' => 1, 'lessonID' => 2, 'quizID' => 3,
        'answers' => [['questionId' => '1', 'value' => 'a']], 'complete' => true]);
    $body = json_decode((string) $t->sent[0]['body'], true);
    same('[{"questionId":"1","value":"a"}]', $body['answers']);
    same('true', $body['complete']);
    same('1', $body['courseID']);
});
test('a PATCH method sends query and body where the spec says', function (): void {
    [$mg, $t] = client();
    $mg->member->updateMemberEmail(['memberuuid' => 'U 1', 'email' => 'x@y.z']);
    $s = $t->sent[0];
    same('PATCH', $s['method']);
    truthy(str_contains($s['url'], 'memberuuid=U%201'), 'query: ' . $s['url']);
    same('{"email":"x@y.z"}', $s['body']);
});
test('every component is attached', function (): void {
    [$mg] = client();
    $spec = json_decode((string) file_get_contents(__DIR__ . '/../../spec/membergate-api.json'), true);
    $n = 0;
    foreach ($spec['components'] as $c => $comp) {
        same($c, $mg->{$c}::COMPONENT);
        foreach ($comp['methods'] as $m => $e) {
            truthy(method_exists($mg->{$c}, $m), "$c.$m");
            same($e['http'], $mg->{$c}::METHODS[$m][0], "$c.$m http");
            $n++;
        }
    }
    same(40, $n, 'methods');
});

// ---- Answers --------------------------------------------------------------

test('a refusal is a Response', function (): void {
    [$mg] = client(new StubTransport('{"error":true,"statuscode":401,"subcode":101,"message":"Invalid Login"}', 401));
    $r = $mg->member->validateMemberLogin(['userid' => 'x', 'password' => 'y']);
    same(false, $r->ok);
    same([401, 101, 'Invalid Login', 401], [$r->status, $r->subcode, $r->message, $r->httpStatus]);
});
test('an answer that is not the API\'s throws', function (): void {
    [$mg] = client(new StubTransport('<html>Bad gateway</html>', 502));
    try {
        $mg->api->validateAPI();
        throw new \RuntimeException('nothing thrown');
    } catch (MembergateException $e) {
        same(502, $e->httpStatus);
        same('<html>Bad gateway</html>', $e->body);
    }
    throws(MembergateException::class, fn () => Response::parse(200, '{"foo":1}'));
    throws(MembergateException::class, fn () => Response::parse(200, '[1,2]'));
    throws(MembergateException::class, fn () => Response::parse(200, ''));
});
test('answers: keys in any case, data as JSON text, error as text', function (): void {
    $r = Response::parse(200, '{"Error":"NO","StatusCode":"200","SubCode":"","Message":"OK","Data":"[{\"x\":12345678901234567890}]"}');
    same(true, $r->ok);
    same(200, $r->status);
    same(null, $r->subcode);
    same([['x' => '12345678901234567890']], $r->data);
    same('NO', $r->raw['Error']);
    $r = Response::parse(200, '{"error":"YES","statuscode":400,"subcode":7,"message":"Bad","data":"{not json"}');
    same([false, 400, 7, '{not json'], [$r->ok, $r->status, $r->subcode, $r->data]);
    $r = Response::parse(503, '{"statuscode":0,"data":"plain"}');
    same([false, 503, 'plain', ''], [$r->ok, $r->status, $r->data, $r->message]);
    $r = Response::parse(200, '{"error":false}');
    same([true, 200, null], [$r->ok, $r->status, $r->data]);
});

// ---- Hosted sign-in -------------------------------------------------------

test('PKCE pair', function (): void {
    [$v, $c] = Client::pkcePair();
    truthy(strlen($v) >= 43 && strlen($v) <= 128, 'verifier length ' . strlen($v));
    truthy(preg_match('/^[A-Za-z0-9_-]+$/', $v . $c) === 1, 'base64url, no padding');
    same(rtrim(strtr(base64_encode(hash('sha256', $v, true)), '+/', '-_'), '='), $c);
    // RFC 7636 appendix B
    same('E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM', rtrim(strtr(base64_encode(hash('sha256', 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk', true)), '+/', '-_'), '='));
    truthy(Client::pkcePair()[0] !== $v, 'random');
});
test('sign-in URL', function (): void {
    same('https://example.com/members/connect.cfm?app=APP&return=myapp%3A%2F%2Fcb&state=s+1&code_challenge=CH&code_challenge_method=S256',
        Client::signInUrl('https://example.com/', 'APP', 'myapp://cb', 's 1', 'CH'));
    same('https://example.com/members/connect.cfm?app=A&return=x&state=~a%2Bb',
        Client::signInUrl('https://example.com', 'A', 'x', '~a+b'));
});

echo "$passed passed, $failed failed\n";
exit($failed ? 1 : 0);
