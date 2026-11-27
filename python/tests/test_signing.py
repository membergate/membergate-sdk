"""Every case in SDK/spec/signing-vectors.json, which the server worked out."""
import json
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'src'))
from membergate_api import signing  # noqa: E402

VECTORS = os.path.join(os.path.dirname(__file__), '..', '..', 'spec', 'signing-vectors.json')


class Vectors(unittest.TestCase):
    def test_vectors(self):
        with open(VECTORS, encoding='utf-8') as f:
            vectors = json.load(f)['vectors']
        self.assertTrue(vectors)
        for v in vectors:
            i, e = v['input'], v['expected']
            with self.subTest(v['name']):
                q = signing.values_to_wire(i['query'])
                if i.get('nonce'):
                    q['mgnonce'] = i['nonce']
                b = signing.values_to_wire(i['body'])
                self.assertEqual(q, e['query_wire'])
                self.assertEqual(b, e['body_wire'])
                qs, enc = signing.encode_query(q)
                self.assertEqual(qs, e['query_string'])
                cq, cb = signing.canonical(enc), signing.canonical(b)
                self.assertEqual(cq, e['canonical_query'])
                self.assertEqual(cb, e['canonical_body'])
                key = signing.signing_key(i['secret_key'], i['timestamp'], i['http_method'], i['component'], i['api_method'])
                self.assertEqual(key, e['signing_key'])
                self.assertEqual(signing.string_to_sign(i['timestamp'], i['http_method'], i['component'], i['api_method'], cq, cb), e['string_to_sign'])
                self.assertEqual(signing.sign(i['secret_key'], i['timestamp'], i['http_method'], i['component'], i['api_method'], cq, cb), e['signature'])


class Names(unittest.TestCase):
    def test_case_duplicates_refused(self):
        with self.assertRaises(signing.MembergateArgumentError):
            signing.values_to_wire({'Page': 1, 'page': 2})

    def test_bad_names_refused(self):
        for bad in ('a b', 'a,b', 'a=b', '', 'caf\u00e9'):
            with self.subTest(bad), self.assertRaises(signing.MembergateArgumentError):
                signing.values_to_wire({bad: 1})

    def test_none_left_out(self):
        self.assertEqual(signing.values_to_wire({'a': None, 'b': ''}), {'b': ''})


if __name__ == '__main__':
    unittest.main()
