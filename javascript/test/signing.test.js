// Every case in SDK/spec/signing-vectors.json, which the server worked out.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import * as signing from '../src/signing.js';

const VECTORS = new URL('../../spec/signing-vectors.json', import.meta.url);

// Integers too big for a JS number (the "big" case) are read as BigInt, as
// a caller holding such a value would have to pass it.
function reviver(key, value, context) {
  if (typeof value === 'number' && !Number.isSafeInteger(value) && context && /^-?[0-9]+$/.test(context.source)) {
    return BigInt(context.source);
  }
  return value;
}

const vectors = JSON.parse(readFileSync(VECTORS, 'utf8'), reviver).vectors;

test('there are vectors', () => {
  assert.ok(vectors.length >= 11);
});

for (const v of vectors) {
  test('vector: ' + v.name, async () => {
    const i = v.input;
    const e = v.expected;
    const q = signing.valuesToWire(i.query);
    if (i.nonce) q.mgnonce = i.nonce;
    const b = signing.valuesToWire(i.body);
    assert.deepEqual(q, e.query_wire);
    assert.deepEqual(b, e.body_wire);
    const [qs, enc] = signing.encodeQuery(q);
    assert.equal(qs, e.query_string);
    if (i.http_method !== 'GET') assert.equal(JSON.stringify(b), e.body_json);
    const cq = signing.canonical(enc);
    const cb = signing.canonical(b);
    assert.equal(cq, e.canonical_query);
    assert.equal(cb, e.canonical_body);
    assert.equal(await signing.signingKey(i.secret_key, i.timestamp, i.http_method, i.component, i.api_method), e.signing_key);
    assert.equal(await signing.stringToSign(i.timestamp, i.http_method, i.component, i.api_method, cq, cb), e.string_to_sign);
    assert.equal(await signing.sign(i.secret_key, i.timestamp, i.http_method, i.component, i.api_method, cq, cb), e.signature);
  });
}

test('names differing only in case are refused', () => {
  assert.throws(() => signing.valuesToWire({ Page: 1, page: 2 }), signing.MembergateArgumentError);
});

test('bad names are refused', () => {
  for (const bad of ['a b', 'a,b', 'a=b', '', 'caf\u00e9']) {
    assert.throws(() => signing.valuesToWire({ [bad]: 1 }), signing.MembergateArgumentError, bad);
  }
});

test('null and undefined are left out, empty strings kept', () => {
  assert.deepEqual(signing.valuesToWire({ a: null, b: '', c: undefined }), { b: '' });
});

test('toWire conversions', () => {
  assert.equal(signing.toWire(true), 'true');
  assert.equal(signing.toWire(false), 'false');
  assert.equal(signing.toWire(0), '0');
  assert.equal(signing.toWire(1.0), '1');
  assert.equal(signing.toWire(1.5), '1.5');
  assert.equal(signing.toWire(-7), '-7');
  assert.equal(signing.toWire(12345678901234567890n), '12345678901234567890');
  assert.equal(signing.toWire({ b: 1, a: [true, null, 'x'] }), '{"b":1,"a":[true,null,"x"]}');
  assert.equal(signing.toWire([{ big: 12345678901234567890n }]), '[{"big":12345678901234567890}]');
  assert.throws(() => signing.toWire(NaN), signing.MembergateArgumentError);
  assert.throws(() => signing.toWire(Infinity), signing.MembergateArgumentError);
});

test('RFC 3986 encoding, including the characters encodeURIComponent leaves alone', () => {
  assert.equal(signing.encodeComponent("A-z0._~!'()* /+&=\u00e9\u{1F600}"),
    'A-z0._~%21%27%28%29%2A%20%2F%2B%26%3D%C3%A9%F0%9F%98%80');
});

test('timestamp is UTC to the second', () => {
  assert.equal(signing.timestamp(new Date(Date.UTC(2026, 10, 27, 14, 5, 9, 789))), '2026-11-27T14:05:09');
  assert.match(signing.timestamp(), /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$/);
});

test('sorting is by lower-case ordinal', () => {
  assert.deepEqual(signing.sortNames(['Zed', 'a_b', 'A1', '_x', 'a-b', 'a.b']), ['_x', 'a-b', 'a.b', 'A1', 'a_b', 'Zed']);
});
