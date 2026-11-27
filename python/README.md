# Membergate API for Python

A client for the Membergate API. It signs every request, has a method for each API call, and helps with hosted sign-in. It has no dependencies and runs on Python 3.9 and later.

```
pip install membergate-api
```

## Quick start

```python
from membergate_api import Membergate

mg = Membergate('https://www.example.com', public_key='YOUR PUBLIC KEY', secret_key='YOUR SECRET KEY')

r = mg.member.validate_member_login(userid='jdoe', password='their password')
if r.ok:
    print('Signed in:', r.data['first_name'], r.data['member_number'])
else:
    print('Refused:', r.status, r.subcode, r.message)
```

You make a key pair on the site's **API Keys** page in the Control Panel. Keep the secret key on your server, never in a browser or a phone app.

## Calling methods

Each API component is an attribute of the client: `mg.member`, `mg.content`, `mg.cfmbb` (the forum), `mg.lms`, `mg.app`, `mg.bettyai` and `mg.api`. Method names are the API's own, in snake case. Arguments are keyword arguments named exactly as in the [API docs](https://www.membergate.com/api/docs/):

```python
mg.cfmbb.get_threads(forumID=3, page=1)
mg.member.update_member_email(memberuuid='E0107B75-...', email='new@example.com')
mg.lms.answer_quiz(memberUUID=uuid, courseID=3, lessonID=9, quizID=4,
                   answers=[{'questionNumber': 1, 'questionId': '12', 'value': 'a'}], complete=True)
```

- If a required argument is missing, the method refuses before sending anything (`MembergateArgumentError`).
- Values may be strings, numbers or booleans. Lists and dicts (for example quiz answers) are sent as JSON text.
- Any other keyword arguments are sent as well, so a call the SDK doesn't list yet still works.
- `mg.request('POST', 'member', 'validateMemberLogin', query={}, body={...})` makes any call by name.

## Responses

Every call returns a `Response`:

| Field | |
|---|---|
| `ok` | `True` when the API did what was asked |
| `status`, `subcode` | the API's status code and sub code, for example 401 and 101 for a wrong password |
| `message` | the API's message |
| `data` | the answer's data: dicts and lists |
| `http_status`, `raw` | the HTTP status, and the whole answer |

A refusal from the API is an ordinary response with `ok` set to `False`. `MembergateError` is raised only when the API can't be reached, or when the answer isn't the API's.

## Hosted sign-in

Hosted sign-in lets the member sign in on the site itself, so your app never sees their password:

```python
from membergate_api import pkce_pair, sign_in_url

verifier, challenge = pkce_pair()          # keep the verifier for the exchange
url = sign_in_url('https://www.example.com', app_id='YOUR APP ID',
                  return_url='https://yourapp.example.com/membergate/callback',
                  state=random_state, code_challenge=challenge)
# ... the member comes back to return_url with ?code=...&state=...
r = mg.member.exchange_sign_in_code(code=code, return_url=return_url, code_verifier=verifier)
```

## How it works

Every request is signed with HMAC-SHA256 and accepted once. The SDK adds a random `mgnonce` value so that two identical calls made in the same second are still two different requests. The rules are in [signing.py](src/membergate_api/signing.py), and the tests check them against cases worked out by the server.

## Tests

```
python -m unittest discover -s tests
MG_SITE=... MG_PUBLIC_KEY=... MG_SECRET_KEY=... python tests/live_test.py
```
