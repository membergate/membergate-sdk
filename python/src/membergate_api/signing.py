"""Request signing for the Membergate API.

The server (cfcs/api/apisign.cfc) rebuilds each request in a canonical form
and signs it the same way; these functions must match it byte for byte.
SDK/spec/signing-vectors.json holds cases worked out by the server itself,
and tests/test_signing.py checks every one.

The rules, in short:

  - Every argument travels as a string.  values_to_wire() does the
    converting: booleans become "true"/"false", numbers their decimal form,
    lists and dicts a compact JSON string; None is left out.  (The server
    turns a JSON true into "YES" and re-orders nested objects when it builds
    its canonical form, so anything but a string cannot be signed reliably.)
  - Names must be unique ignoring case (the server's structs ignore case)
    and made of letters, digits, "_", "-" and ".".
  - Canonical form: {"name":"value",...} - names sorted by their lower-case
    form, values exactly as sent (no escaping), or {} when there are none.
    The query string's values are signed as they appear in the URL, that is
    percent-encoded; the body's as they are once the JSON is read.
  - Signing key: HMAC-SHA256 chained over timestamp, HTTP method, component
    and API method, starting from "MGAPI" + secret key.  Each step's key is
    the previous step's upper-case hex digest, used as text.
  - String to sign: HMACSHA256, timestamp, HTTP method, component, API
    method, SHA-256 of the canonical query, SHA-256 of the canonical body -
    joined with "\\n".  Digests are upper-case hex.
"""
import hashlib
import hmac
import json
import re
from datetime import datetime, timezone
from urllib.parse import quote

ALGORITHM = 'HMACSHA256'
_NAME = re.compile(r'^[A-Za-z0-9_.\-]+$')


class MembergateArgumentError(ValueError):
    """An argument the SDK cannot send: missing, unnamed, or duplicated."""


def to_wire(value):
    """One argument value as the string that is sent (None: not sent)."""
    if value is None:
        return None
    if isinstance(value, bool):
        return 'true' if value else 'false'
    if isinstance(value, (int, float)):
        if isinstance(value, float) and value.is_integer():
            return str(int(value))
        return str(value)
    if isinstance(value, (list, tuple, dict)):
        return json.dumps(value, ensure_ascii=False, separators=(',', ':'))
    return str(value)


def values_to_wire(args):
    """{name: value} -> {name: string}, checking the names."""
    out = {}
    seen = {}
    for name, value in (args or {}).items():
        if not isinstance(name, str) or not _NAME.match(name):
            raise MembergateArgumentError('Argument names may use letters, digits, "_", "-" and "." only: %r' % (name,))
        if name.lower() in seen:
            raise MembergateArgumentError('Arguments %r and %r differ only in case; the API treats them as one.' % (seen[name.lower()], name))
        seen[name.lower()] = name
        wire = to_wire(value)
        if wire is not None:
            out[name] = wire
    return out


def sort_names(names):
    return sorted(names, key=lambda n: n.lower())


def canonical(fields):
    """The server's canonical form of a set of fields (already strings)."""
    if not fields:
        return '{}'
    return '{' + ','.join('"%s":"%s"' % (k, fields[k]) for k in sort_names(fields)) + '}'


def encode_component(value):
    """RFC 3986 percent-encoding: A-Z a-z 0-9 - . _ ~ stay, all else is %XX of UTF-8."""
    return quote(value, safe='-._~')


def encode_query(fields):
    """(query string, {name: encoded value}) - the second is what is signed."""
    encoded = {k: encode_component(v) for k, v in fields.items()}
    return '&'.join('%s=%s' % (k, encoded[k]) for k in sort_names(encoded)), encoded


def sha256_hex(text):
    return hashlib.sha256(text.encode('utf-8')).hexdigest().upper()


def hmac_hex(key, message):
    return hmac.new(key.encode('utf-8'), message.encode('utf-8'), hashlib.sha256).hexdigest().upper()


def timestamp(now=None):
    """UTC, to the second: 2026-11-27T14:05:09"""
    now = now or datetime.now(timezone.utc)
    return now.astimezone(timezone.utc).strftime('%Y-%m-%dT%H:%M:%S')


def signing_key(secret_key, ts, http_method, component, api_method):
    key = 'MGAPI' + secret_key
    for part in (ts, http_method.upper(), component, api_method):
        key = hmac_hex(key, part)
    return key


def string_to_sign(ts, http_method, component, api_method, canonical_query, canonical_body):
    return '\n'.join([ALGORITHM, ts, http_method.upper(), component, api_method,
                      sha256_hex(canonical_query), sha256_hex(canonical_body)])


def sign(secret_key, ts, http_method, component, api_method, canonical_query, canonical_body):
    key = signing_key(secret_key, ts, http_method, component, api_method)
    return hmac_hex(key, string_to_sign(ts, http_method, component, api_method, canonical_query, canonical_body))
