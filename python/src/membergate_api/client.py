"""The Membergate API client: signing, sending and reading the answer.

    from membergate_api import Membergate

    mg = Membergate('https://www.example.com', public_key='...', secret_key='...')
    r = mg.member.validate_member_login(userid='jdoe', password='...')
    if r.ok:
        print(r.data['member_number'])
    else:
        print(r.status, r.subcode, r.message)

Every call returns a Response.  An answer from the API - including a refusal
such as 401 for a wrong password - is a Response with ok False; only a
failure to reach the API, or an answer that is not the API's, raises
MembergateError.
"""
import base64
import hashlib
import json
import secrets
import ssl
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from typing import Any, Optional
from urllib.parse import urlencode

from . import signing
from .signing import MembergateArgumentError

__all__ = ['Membergate', 'Response', 'MembergateError', 'MembergateArgumentError', 'pkce_pair', 'sign_in_url']

USER_AGENT = 'membergate-api-python/%s'


class MembergateError(Exception):
    """The API could not be reached, or answered with something that is not the API's JSON."""

    def __init__(self, message, http_status=None, body=None):
        super().__init__(message)
        self.http_status = http_status
        self.body = body


@dataclass
class Response:
    ok: bool
    status: int
    subcode: Optional[int]
    message: str
    data: Any
    http_status: int
    raw: dict = field(repr=False, default_factory=dict)

    def __bool__(self):
        return self.ok


def _lower_keys(d):
    return {str(k).lower(): v for k, v in d.items()} if isinstance(d, dict) else {}


def _int_or_none(v):
    try:
        return int(v)
    except (TypeError, ValueError):
        return None


def parse_response(http_status, text):
    try:
        body = json.loads(text) if text else None
    except ValueError:
        body = None
    if not isinstance(body, dict):
        raise MembergateError('The answer was not the API\'s JSON (HTTP %s).' % http_status, http_status, text)
    low = _lower_keys(body)
    if 'statuscode' not in low and 'error' not in low:
        raise MembergateError('The answer was not the API\'s JSON (HTTP %s).' % http_status, http_status, text)
    data = low.get('data')
    if isinstance(data, str) and data[:1] in '[{':
        try:
            data = json.loads(data)
        except ValueError:
            pass
    status = _int_or_none(low.get('statuscode')) or http_status
    error = low.get('error')
    if isinstance(error, str):
        error = error.strip().lower() in ('true', 'yes', '1')
    ok = (not error) if error is not None else 200 <= status < 300
    return Response(ok=bool(ok), status=status, subcode=_int_or_none(low.get('subcode')),
                    message=str(low.get('message') or ''), data=data, http_status=http_status, raw=body)


class Membergate:
    """A client for one Membergate site's API."""

    def __init__(self, site_url, public_key, secret_key, timeout=30, verify_tls=True, nonce=True):
        from . import __version__
        from ._generated import attach
        site_url = site_url.rstrip('/')
        if not site_url.lower().startswith('https://'):
            raise ValueError('The API only answers over https.')
        self.site_url = site_url
        self.endpoint = site_url + '/api/request.cfm'
        self.public_key = public_key
        self._secret_key = secret_key
        self.timeout = timeout
        self.nonce = nonce
        self._ssl = None if verify_tls else ssl._create_unverified_context()
        self._agent = USER_AGENT % __version__
        attach(self)

    def __repr__(self):
        return 'Membergate(%r, public_key=%r)' % (self.site_url, self.public_key)

    def request(self, http_method, component, api_method, query=None, body=None, timestamp=None, nonce=None):
        """One signed call.  query and body are {name: value}; values are converted with signing.to_wire."""
        http_method = http_method.upper()
        if http_method not in ('GET', 'POST', 'PATCH'):
            raise MembergateArgumentError('The API takes GET, POST and PATCH only.')
        q = signing.values_to_wire(query)
        b = signing.values_to_wire(body)
        if http_method == 'GET' and b:
            raise MembergateArgumentError('A GET call has no body; send its arguments in the query.')
        # Every signature is accepted once, and the timestamp is to the second:
        # a random value in the query makes two identical calls in the same
        # second two different requests.  The API ignores it.
        if any(name.lower() == 'mgnonce' for name in list(q) + list(b)):
            raise MembergateArgumentError('"mgnonce" is the SDK\'s own argument.')
        if nonce is None and self.nonce:
            nonce = secrets.token_hex(8)
        if nonce:
            q['mgnonce'] = nonce
        qs, q_encoded = signing.encode_query(q)
        ts = timestamp or signing.timestamp()
        canonical_query = signing.canonical(q_encoded)
        canonical_body = signing.canonical(b)
        sig = signing.sign(self._secret_key, ts, http_method, component, api_method, canonical_query, canonical_body)
        headers = {
            'publickey': self.public_key,
            'timestamp': ts,
            'component': component,
            'method': api_method,
            'signature': sig,
            'Accept': 'application/json',
            'User-Agent': self._agent,
        }
        data = None
        if http_method != 'GET':
            data = json.dumps(b, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
            headers['Content-Type'] = 'application/json; charset=utf-8'
        url = self.endpoint + ('?' + qs if qs else '')
        req = urllib.request.Request(url, data=data, method=http_method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=self.timeout, context=self._ssl) as resp:
                status, text = resp.status, resp.read().decode('utf-8', 'replace')
        except urllib.error.HTTPError as e:
            status, text = e.code, e.read().decode('utf-8', 'replace')
        except (urllib.error.URLError, OSError) as e:
            raise MembergateError('Could not reach %s: %s' % (self.endpoint, e)) from e
        return parse_response(status, text)


def pkce_pair():
    """(code_verifier, code_challenge) for hosted sign-in (RFC 7636, S256)."""
    verifier = secrets.token_urlsafe(48)[:64]
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode('ascii')).digest()).decode('ascii').rstrip('=')
    return verifier, challenge


def sign_in_url(site_url, app_id, return_url, state, code_challenge=None):
    """Where to send a member for hosted sign-in; exchange the code with member.exchange_sign_in_code."""
    params = [('app', app_id), ('return', return_url), ('state', state)]
    if code_challenge:
        params += [('code_challenge', code_challenge), ('code_challenge_method', 'S256')]
    return site_url.rstrip('/') + '/members/connect.cfm?' + urlencode(params)
