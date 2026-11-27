# Membergate API for PHP

A client for the Membergate API. It signs every request, has a method for each API call, and helps with hosted sign-in. It runs on PHP 8.1 and later and needs only the `curl`, `json` and `hash` extensions, with no other packages.

```
composer require membergate/membergate-api
```

Without Composer, `require 'path/to/membergate-api/autoload.php';` does the same job.

## Quick start

```php
use Membergate\Api\Client;

$mg = new Client('https://www.example.com', 'YOUR PUBLIC KEY', 'YOUR SECRET KEY');

$r = $mg->member->validateMemberLogin(['userid' => 'jdoe', 'password' => 'their password']);
if ($r->ok) {
    echo 'Signed in: ', $r->data['first_name'], ' ', $r->data['member_number'];
} else {
    echo 'Refused: ', $r->status, '/', $r->subcode, ' ', $r->message;
}
```

You make a key pair on the site's **API Keys** page in the Control Panel. Keep the secret key on your server. Never put it in a browser or a phone app.

The last argument takes options, all of them optional:

| Option | Default | |
|---|---|---|
| `timeout` | `30` | seconds to wait for an answer |
| `verifyTls` | `true` | check the site's certificate (leave it on) |
| `nonce` | `true` | add a random `mgnonce` to every call (see "How it works") |
| `transport` | `CurlTransport` | anything implementing `Membergate\Api\Transport`, for example a stub in tests |

## Calling methods

Each API component is a property of the client: `$mg->member`, `$mg->content`, `$mg->cfmbb` (the forum), `$mg->lms`, `$mg->app`, `$mg->bettyai` and `$mg->api`. Method names are the API's own. Each method takes one array of arguments, named exactly as in the [API docs](https://www.membergate.com/api/docs/):

```php
$mg->cfmbb->getThreads(['forumID' => 3, 'page' => 1]);
$mg->member->updateMemberEmail(['memberuuid' => 'E0107B75-...', 'email' => 'new@example.com']);
$mg->lms->answerQuiz([
    'memberUUID' => $uuid, 'courseID' => 3, 'lessonID' => 9, 'quizID' => 4,
    'answers' => [['questionNumber' => 1, 'questionId' => '12', 'value' => 'a']],
    'complete' => true,
]);
```

- If a required argument is missing or `null`, or an argument has the wrong type (for example `'first'` for an integer), the method throws `ArgumentException` before sending anything. It does the same when a "send exactly one of" rule is broken, or when a name is given twice with different capitalization.
- Values may be strings, numbers or booleans. Arrays and objects (for example quiz answers) are sent as JSON text.
- Any other keys are sent as well, in the query for a GET call and the body otherwise. A call the SDK doesn't list yet still works.
- `$mg->request('POST', 'member', 'validateMemberLogin', $query, $body)` makes any call by name.

Each method's PHPDoc lists its arguments, with an `array{...}` shape that editors and static analysis tools can check.

## Responses

Every call returns a `Membergate\Api\Response`:

| Property | |
|---|---|
| `ok` | `true` when the API did what was asked |
| `status`, `subcode` | the API's status code and sub code, for example 401 and 101 for a wrong password |
| `message` | the API's message |
| `data` | the answer's data, as arrays (data sent as JSON text is decoded) |
| `httpStatus`, `raw` | the HTTP status, and the whole answer |

A refusal from the API is an ordinary response with `ok` set to `false`.

## Hosted sign-in

Hosted sign-in lets the member sign in on the site itself, so your app never sees their password:

```php
[$verifier, $challenge] = Client::pkcePair();   // keep the verifier for the exchange
$url = Client::signInUrl('https://www.example.com', 'YOUR APP ID',
    'https://yourapp.example.com/membergate/callback', $state, $challenge);
// ... the member comes back to the return URL with ?code=...&state=...
$r = $mg->member->exchangeSignInCode(['code' => $code, 'return_url' => $returnUrl, 'code_verifier' => $verifier]);
```

## Errors

| Exception | When |
|---|---|
| `Membergate\Api\ArgumentException` | an argument can't be sent: missing, the wrong type, a bad name, or not UTF-8 text. Nothing was sent. |
| `Membergate\Api\MembergateException` | the API couldn't be reached, or the answer wasn't the API's. `httpStatus` and `body` hold what came back, if anything did. |

If PHP on Windows reports "unable to get local issuer certificate", PHP has no list of certificate authorities. Point `curl.cainfo` in `php.ini` at a CA bundle. Don't turn off `verifyTls`.

## How it works

Every request is signed with HMAC-SHA256, and each signature is accepted once. The SDK adds a random `mgnonce` value so that two identical calls made in the same second are still two different requests. The rules are in [src/Signing.php](src/Signing.php), and the tests check them against cases worked out by the server.

The classes in `src/Generated` are built from the API description, `spec/membergate-api.json` at the top of this repository. Don't edit them by hand.

## Tests

```
php tests/run.php
MG_SITE=... MG_PUBLIC_KEY=... MG_SECRET_KEY=... php tests/live_test.php
```
