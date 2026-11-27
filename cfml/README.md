# Membergate API for ColdFusion (CFML)

A client for the Membergate API. It signs every request, has a method for each API call, and helps with hosted sign-in. It's written in script-syntax components with no dependencies, and it needs no application scope or framework. It runs on Adobe ColdFusion 2021 and later and on Lucee 5.4 and later.

```
box install membergate-api
```

CommandBox puts it in `modules/membergate`, so you create the client with `new modules.membergate.Membergate(...)`. If you don't use CommandBox, copy this folder into your application, for example as `/lib/membergate`. Then create the client by its dotted path (`new lib.membergate.Membergate(...)`), or add a mapping. The SDK finds its own components relative to itself, so any folder works.

## Quick start

```cfml
mg = new Membergate(
    siteUrl   = "https://www.example.com",
    publicKey = "YOUR PUBLIC KEY",
    secretKey = "YOUR SECRET KEY"
);

r = mg.member.validateMemberLogin(userid = "jdoe", password = form.password);
if (r.ok) {
    writeOutput("Signed in: " & r.data.first_name & " " & r.data.member_number);
} else {
    writeOutput("Refused: " & r.status & "/" & r.subcode & " " & r.message);
}
```

You make a key pair on the site's **API Keys** page in the Control Panel. Keep the secret key on your server. Never put it in a browser or a phone app.

The client is safe to keep in the application scope and share between requests.

Constructor arguments:

| Argument | Default | |
|---|---|---|
| `siteUrl` | | the site's address. It must be https. |
| `publicKey`, `secretKey` | | the key pair |
| `timeout` | `30` | seconds |
| `nonce` | `true` | adds a random `mgnonce` to every call (see [How it works](#how-it-works)) |
| `verifyTls` | `true` | `false` skips the certificate check. Use it only for a development site (see [Development sites](#development-sites)). |
| `transport` | cfhttp | any object with `send(req)` (see [Transports](#transports)) |

## Calling methods

Each API component is a property of the client: `mg.member`, `mg.content`, `mg.cfmbb` (the forum), `mg.lms`, `mg.app`, `mg.bettyai` and `mg.api`. Method names and argument names are exactly the API's own, as in the [API docs](https://www.membergate.com/api/docs/). Pass arguments by name, or as an `argumentCollection` struct:

```cfml
mg.cfmbb.getThreads(forumID = 3, page = 1);
mg.member.updateMemberEmail(memberuuid = "E0107B75-...", email = "new@example.com");
mg.member.createSignInLink(argumentCollection = {"member_number": 1234, "destination": "/members/lms/index.cfm"});

answer = [:];
answer["questionNumber"] = 1;
answer["questionId"] = "12";
answer["value"] = "a";
mg.lms.answerQuiz(memberUUID = uuid, courseID = 3, lessonID = 9, quizID = 4,
                  answers = [answer], complete = true);
```

- **Checks before sending.** If a required argument is missing or null, or a "send exactly one of" rule is broken, the method throws `Membergate.ArgumentError` and sends nothing. The same happens when a value has the wrong type, such as `page = "first"` where the API wants an integer.
- **Values.** Values can be strings, numbers or booleans. A real boolean is sent as `true`/`false`, but the string `"yes"` is sent as it is. Numbers go in decimal form, and strings exactly as given, so `"007"` stays `"007"`. Arrays and structs, such as quiz answers, are sent as compact JSON text.
- **Struct keys.** Adobe ColdFusion upper-cases unquoted struct keys: `{questionId: "12"}` arrives as `QUESTIONID`. Quote the keys (`{"questionId": "12"}`) or set them with brackets, as above. An ordered struct (`[:]`) also keeps the order you set the keys in.
- **Extra arguments.** Any other named arguments are sent as well, in the query for GET and in the body otherwise. So a call the SDK doesn't list yet still works.
- **Names ignore case.** CFML argument names aren't case-sensitive, so `UserID = "x"` is the `userid` argument, and it's sent spelled the way the API spells it.
- **Calls by name.** `mg.request("POST", "member", "validateMemberLogin", {}, {"userid": "jdoe", "password": "..."})` makes any call by name, with the query struct first and then the body. It takes argument names exactly as you give them, and it refuses two names that differ only in case.

## Responses

Every call returns a struct:

| Key | |
|---|---|
| `ok` | `true` when the API did what was asked |
| `status`, `subcode` | the API's status code and sub code, for example 401 and 101 for a wrong password. `subcode` is `""` when the API sends none. |
| `message` | the API's message |
| `data` | the answer's data, as structs and arrays. It's `""` when the API sends none. |
| `httpStatus`, `raw` | the HTTP status, and the whole answer |

A refusal from the API is an ordinary response with `ok` set to `false`. The SDK throws only in these cases:

| Type | When |
|---|---|
| `Membergate.ArgumentError` | an argument can't be sent. Nothing was sent. |
| `Membergate.Error` | the API couldn't be reached, or the answer wasn't the API's. When there was an answer, `errorCode` holds its HTTP status and `extendedInfo` holds its start. |

```cfml
try {
    r = mg.api.validateAPI();
} catch (Membergate.Error e) {
    // network trouble, or something other than the API answered
}
```

## Hosted sign-in

Hosted sign-in lets the member sign in on the site itself, so your app never sees their password:

```cfml
pair = mg.pkcePair();                     // {verifier, challenge}
session.mgVerifier = pair.verifier;       // keep the verifier for the exchange
session.mgState = createUUID();
location(url = mg.signInUrl(
    appId         = "YOUR APP ID",
    returnUrl     = "https://yourapp.example.com/membergate/callback.cfm",
    state         = session.mgState,
    codeChallenge = pair.challenge
), addToken = false);

// callback.cfm: the member comes back with ?code=...&state=...
if (compare(url.state, session.mgState) == 0) {
    r = mg.member.exchangeSignInCode(code = url.code,
        return_url = "https://yourapp.example.com/membergate/callback.cfm",
        code_verifier = session.mgVerifier);
}
```

You can also use these helpers without a client: `new HostedSignIn().signInUrl(siteUrl, appId, returnUrl, state, codeChallenge)`.

## How it works

Every request is signed with HMAC-SHA256, and the server accepts each signature once. The SDK adds a random `mgnonce` value to every call, so two identical calls made in the same second are still two different requests. The signing rules are in [Signing.cfc](Signing.cfc), and the tests check them against cases worked out by the server.

The files:

| File | |
|---|---|
| `Membergate.cfc` | the client: checking arguments, signing, sending, reading answers |
| `Signing.cfc` | the signing rules, percent-encoding and the JSON writer |
| `HostedSignIn.cfc` | the PKCE pair and the sign-in address |
| `HttpTransport.cfc` | sends with `cfhttp` (the default) |
| `JavaHttpTransport.cfc`, `TrustAllCertificates.cfc` | send with Java's `java.net.http` client instead (used for `verifyTls = false`) |
| `components/` | one component per API component, generated from the API description, `spec/membergate-api.json` at the top of this repository. Don't edit these. |

### Transports

A transport is any object with `send(req)`. `req` is a struct with `method`, `url`, `headers`, `body` (`""` for GET) and `timeout`. The transport returns `{status, text}`: the HTTP status code and the answer's body. When there's no answer at all, it throws `Membergate.Error`. Pass your own as `transport` to use a proxy, add logging, or test without a network. The tests use `tests/StubTransport.cfc` this way.

### Development sites

`cfhttp` can't skip the certificate check. If your development site's certificate comes from a CA that your JVM doesn't trust (a local mkcert CA, say), it's better to add that CA to the JVM's truststore. Otherwise, pass `verifyTls = false`. The client then sends with `JavaHttpTransport`, which accepts any certificate chain but still checks the host name. Never use it against a real site.

## Tests

The tests run in a CFML server. Copy the `SDK` folder's `cfml` and `spec` folders side by side under a webroot, then write `cfml/tests/runconfig.cfm`. Never publish that file, and remove the copy when you're done:

```cfml
<cfset runConfig = {key: "a long random string",
    live: {site: "https://dev.example.com", publicKey: "...", secretKey: "...", verifyTls: true}}>
```

Then call:

```
https://<host>/<path>/cfml/tests/run.cfm?k=<key>&suite=unit
https://<host>/<path>/cfml/tests/run.cfm?k=<key>&suite=live
```

The output is plain text, and the last line is `N passed, M failed`.

- **Unit tests** (`tests/UnitTests.cfc`) cover every signing vector, the argument checks, the requests the client builds (sent to a stub transport), reading answers, and hosted sign-in. They need no network.
- **The live test** (`tests/LiveTest.cfc`) runs the nine checks that every SDK shares against a test site, using a key pair made on that site's API Keys page.

If the runner can't work out the SDK's dotted component path from the webroot (because of a mapping, say), set `sdkPath` in `runConfig`. Set `vectorsPath` if `signing-vectors.json` is somewhere else.

## Lucee

The SDK uses only functions that Adobe ColdFusion and Lucee share, such as `hmac`, `hash`, `cfhttp` in script, ordered structs, closures and `createDynamicProxy`. It has been tested on Adobe ColdFusion 2025. Lucee hasn't been tested yet. If anything fails there, look first at `HttpTransport.cfc`, which reads the cfhttp result's `status_code` or `statusCode`, and at the Java calls in `JavaHttpTransport.cfc`.
