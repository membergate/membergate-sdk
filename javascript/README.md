# @membergate/api

The Membergate API client for JavaScript and TypeScript.  It signs every
call the way the API expects, checks your arguments before anything is
sent, and gives you each answer as a plain response object.

- Plain modern JavaScript (ES modules), no runtime dependencies.
- Full TypeScript types: every API method has its own arguments type, with
  the API's descriptions as JSDoc.
- Uses the global `fetch` and the Web Crypto API, so it runs on Node 18+,
  Deno, Bun, Cloudflare Workers and other server runtimes.

> **Server side only.**  The secret key signs every call; anyone who has it
> can call your site's API as your app.  Never put it in a web page or a
> browser bundle.  The client logs a warning if it finds itself running in
> a browser.

## Install

```sh
npm install @membergate/api
```

## Quick start

JavaScript:

```js
import { Membergate } from '@membergate/api';

const mg = new Membergate({
  siteUrl: 'https://www.example.com',
  publicKey: process.env.MG_PUBLIC_KEY,
  secretKey: process.env.MG_SECRET_KEY,
});

const r = await mg.member.validateMemberLogin({ userid: 'jdoe', password: 'secret' });
if (r.ok) {
  console.log('Signed in:', r.data.member_number);
} else {
  console.log('Refused:', r.status, r.subcode, r.message);
}
```

TypeScript:

```ts
import { Membergate, type MembergateResponse, type CfmbbGetThreadsArgs } from '@membergate/api';

const mg = new Membergate({ siteUrl: 'https://www.example.com', publicKey: PUBLIC_KEY, secretKey: SECRET_KEY });

const args: CfmbbGetThreadsArgs = { forumID: '12', page: 1 };
const threads: MembergateResponse = await mg.cfmbb.getThreads(args);
```

Options for `new Membergate({...})`:

| Option | Default | |
|---|---|---|
| `siteUrl` | (required) | The site's address; https only. |
| `publicKey`, `secretKey` | (required) | The API key pair from the site's Control Panel. |
| `timeout` | `30000` | Milliseconds to wait for an answer; `0` for no limit. |
| `nonce` | `true` | Adds a random `mgnonce` value to every call (see below). |
| `fetch` | `globalThis.fetch` | Any fetch-compatible function, e.g. for a proxy, custom TLS or tests. |

## Calling methods

Each API component is a property of the client and each method keeps the
API's own name: `mg.member.validateMemberLogin`, `mg.cfmbb.getThreads`,
`mg.lms.answerQuiz`, `mg.api.validateAPI` and so on.  Every method takes one
object of arguments, named exactly as in the API documentation, and returns
a promise of a response.

```js
await mg.api.validateAPI();                                   // checks your keys
await mg.member.getMemberByMemberNumber({ member_number: 1234 });
await mg.member.updateMemberEmail({ memberuuid: uuid, email: 'new@example.com' });
await mg.member.createSignInLink({ memberuuid: uuid, destination: '/members/lms/index.cfm' });
await mg.lms.answerQuiz({
  memberUUID: uuid, courseID: 3, lessonID: 9, quizID: 4,
  answers: [{ questionNumber: 1, questionId: '12', value: 'a' }],
  complete: true,
});
```

Before anything is sent the client checks the arguments and throws a
`MembergateArgumentError` if:

- a required argument is missing (or `null`/`undefined`);
- a method that needs exactly one of several arguments (such as
  `member_number` or `memberuuid` for `createSignInLink`) gets none or more
  than one;
- a value has the wrong type: integers take a whole number, a BigInt or a
  string of digits; booleans take `true`/`false` or the strings
  `true`, `false`, `yes`, `no`, `1`, `0`; strings take a string or a number;
  JSON arguments take anything;
- the same name is given twice ignoring case (`userid` and `UserID`) - the
  API treats names without regard to case;
- a name has characters other than letters, digits, `_`, `-` and `.`.

Every value is sent as a string: `true`/`false` as `"true"`/`"false"`,
numbers in decimal, arrays and objects as compact JSON (that is how
`answers` above travels), and `null`/`undefined` are left out.  Keys the
API method does not list are passed through as they are - in the query for
GET methods and in the body otherwise - so you can use arguments added to
the API after this release.

`mg.request(httpMethod, component, apiMethod, query, body)` makes any signed
call directly, without the argument checks:

```js
const r = await mg.request('GET', 'cfmbb', 'getThreads', { forumID: '12', page: 1 });
```

## Responses

Every call resolves to a `MembergateResponse`:

| Field | |
|---|---|
| `ok` | `true` when the API did what was asked. |
| `status` | The API's status code (200, 401, 404, ...). |
| `subcode` | The API's subcode, or `null`. 401/101 is a wrong user ID or password; 401/3 a bad signature. |
| `message` | The API's message. |
| `data` | The answer's data, already decoded from JSON (also when the API sends it as JSON text). |
| `httpStatus` | The HTTP status. |
| `raw` | The whole answer as the API sent it. |

An answer from the API is always a response, including a refusal: a wrong
password is `ok: false` with `status` 401 and `subcode` 101, not an
exception.

## Errors

- `MembergateArgumentError` - thrown (as a rejected promise) before
  sending, for the argument problems listed above.
- `MembergateError` - the API could not be reached (network failure,
  timeout, TLS problem), or the answer was not the API's JSON (for example
  an error page from a proxy).  `httpStatus` and `body` hold what came back,
  when anything did; `cause` holds the underlying error.

```js
import { MembergateError, MembergateArgumentError } from '@membergate/api';

try {
  const r = await mg.member.passwordReset({ email });
  if (!r.ok) console.log(r.message);
} catch (e) {
  if (e instanceof MembergateArgumentError) { /* a bug in the call */ }
  else if (e instanceof MembergateError) { /* try again later */ }
  else throw e;
}
```

## Hosted sign-in with PKCE

Hosted sign-in sends the member to the site's own sign-in page and brings
them back to your app with a one-time code.  Use PKCE so that a stolen code
is useless on its own:

```js
import { pkcePair, signInUrl } from '@membergate/api';

// 1. Before sending the member away: keep the verifier and state (e.g. in the session).
const { codeVerifier, codeChallenge } = await pkcePair();
const state = crypto.randomUUID();
const url = signInUrl({
  siteUrl: 'https://www.example.com',
  appId: 'YOUR-APP-ID',
  returnUrl: 'https://app.example.com/callback',
  state,
  codeChallenge,
});
// redirect the member to url

// 2. Back at returnUrl with ?code=...&state=... - check state first, then:
const r = await mg.member.exchangeSignInCode({
  code,
  code_verifier: codeVerifier,
  return_url: 'https://app.example.com/callback',
});
if (r.ok) console.log('Signed in:', r.data);
```

`pkcePair()` is async because it uses the Web Crypto API.

## The nonce

The API accepts each signature once, and signatures carry a timestamp to
the second, so two identical calls in the same second would otherwise look
like a replay.  The client therefore adds a random 16-hex-digit `mgnonce`
value to the query of every call; the API ignores it.  `mgnonce` is
reserved: passing it yourself is an error.  Turn it off with
`nonce: false` only if you have a reason to.

## How requests are signed

You do not need this to use the client; it is for checking and for other
languages.  The rules are in `src/signing.js` and in the reference SDK's
`SDK/python/src/membergate_api/signing.py`, and `test/signing.test.js`
checks every case in `SDK/spec/signing-vectors.json`, which the server
itself worked out.  The signing functions are exported:

```js
import { signing } from '@membergate/api';            // or '@membergate/api/signing'
const sig = await signing.sign(secretKey, ts, 'GET', 'api', 'validateAPI', '{}', '{}');
```

## Tests

```sh
npm test                                  # signing vectors, arguments, requests, answers, typings
MG_TSC=path/to/typescript/lib/tsc.js npm test   # also type-checks test/types/usage.ts
MG_SITE=https://dev.example.com MG_PUBLIC_KEY=... MG_SECRET_KEY=... npm run test:live
```

The generated files (`src/generated.js`, `src/generated.d.ts`) are built
from the API description, `spec/membergate-api.json` at the top of this
repository; don't edit them by hand.
