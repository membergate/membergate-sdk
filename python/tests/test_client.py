"""The client without a network: arguments, the request it would send, and reading answers."""
import json
import os
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'src'))
from membergate_api import Membergate, MembergateArgumentError, MembergateError, pkce_pair, sign_in_url  # noqa: E402
from membergate_api import client as client_mod  # noqa: E402
from membergate_api import signing  # noqa: E402


class FakeResponse:
    def __init__(self, status, body):
        self.status, self._body = status, body

    def read(self):
        return self._body.encode('utf-8')

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def capture(answer='{"ERROR":false,"STATUSCODE":200,"MESSAGE":"OK","DATA":{"a":1}}', status=200):
    sent = {}

    def fake(req, timeout=None, context=None):
        sent['req'] = req
        return FakeResponse(status, answer)
    return sent, mock.patch.object(client_mod.urllib.request, 'urlopen', fake)


class Arguments(unittest.TestCase):
    def setUp(self):
        self.mg = Membergate('https://example.com/', 'PUB', 'SECRET')

    def test_https_only(self):
        with self.assertRaises(ValueError):
            Membergate('http://example.com', 'P', 'S')

    def test_missing_required(self):
        with self.assertRaises(TypeError):
            self.mg.member.validate_member_login(userid='x')

    def test_required_none(self):
        with self.assertRaises(MembergateArgumentError):
            self.mg.member.validate_member_login(userid='x', password=None)

    def test_one_of(self):
        with self.assertRaises(MembergateArgumentError):
            self.mg.member.create_sign_in_link()
        with self.assertRaises(MembergateArgumentError):
            self.mg.member.create_sign_in_link(member_number=1, memberuuid='X')

    def test_type_checked(self):
        with self.assertRaises(MembergateArgumentError):
            self.mg.cfmbb.get_threads(forumID='1', page='first')

    def test_extra_twice(self):
        with self.assertRaises(MembergateArgumentError):
            self.mg.member.validate_member_login(userid='x', password='y', UserID='z')


class Sending(unittest.TestCase):
    def setUp(self):
        self.mg = Membergate('https://example.com', 'PUB', 'SECRET')

    def test_get(self):
        sent, patch = capture()
        with patch:
            r = self.mg.cfmbb.get_threads(forumID=3, page=1)
        req = sent['req']
        self.assertEqual(req.get_method(), 'GET')
        self.assertTrue(req.full_url.startswith('https://example.com/api/request.cfm?forumID=3&mgnonce='))
        self.assertIsNone(req.data)
        h = {k.lower(): v for k, v in req.header_items()}
        self.assertEqual((h['publickey'], h['component'], h['method']), ('PUB', 'cfmbb', 'getThreads'))
        self.assertTrue(r.ok)
        self.assertEqual(r.data, {'a': 1})

    def test_signature_matches_signing(self):
        sent, patch = capture()
        with patch:
            self.mg.request('PATCH', 'member', 'updateMemberEmail', {'memberuuid': 'U-1'}, {'email': 'a@b.c'}, timestamp='2026-11-27T00:00:00', nonce='n1')
        req = sent['req']
        h = {k.lower(): v for k, v in req.header_items()}
        cq = signing.canonical({'memberuuid': 'U-1', 'mgnonce': 'n1'})
        cb = signing.canonical({'email': 'a@b.c'})
        self.assertEqual(h['signature'], signing.sign('SECRET', '2026-11-27T00:00:00', 'PATCH', 'member', 'updateMemberEmail', cq, cb))
        self.assertEqual(json.loads(req.data), {'email': 'a@b.c'})

    def test_json_argument(self):
        sent, patch = capture()
        with patch:
            self.mg.lms.answer_quiz(memberUUID='M', courseID=1, lessonID=2, quizID=3, answers=[{'questionId': '1', 'value': 'a'}], complete=True)
        body = json.loads(sent['req'].data)
        self.assertEqual(body['answers'], '[{"questionId":"1","value":"a"}]')
        self.assertEqual(body['complete'], 'true')
        self.assertEqual(body['courseID'], '1')

    def test_refusal_is_a_response(self):
        sent, patch = capture('{"error":true,"statuscode":401,"subcode":101,"message":"Invalid Login"}', 401)
        with patch:
            r = self.mg.member.validate_member_login(userid='x', password='y')
        self.assertFalse(r.ok)
        self.assertEqual((r.status, r.subcode, r.message), (401, 101, 'Invalid Login'))

    def test_not_the_api(self):
        sent, patch = capture('<html>Bad gateway</html>', 502)
        with patch, self.assertRaises(MembergateError):
            self.mg.api.validate_api()

    def test_mgnonce_reserved(self):
        with self.assertRaises(MembergateArgumentError):
            self.mg.request('GET', 'api', 'validateAPI', {'MGNonce': '1'})


class HostedSignIn(unittest.TestCase):
    def test_pkce(self):
        v, c = pkce_pair()
        self.assertTrue(43 <= len(v) <= 128)
        self.assertNotIn('=', c)

    def test_url(self):
        u = sign_in_url('https://example.com/', 'APP', 'myapp://cb', 's 1', 'CH')
        self.assertEqual(u, 'https://example.com/members/connect.cfm?app=APP&return=myapp%3A%2F%2Fcb&state=s+1&code_challenge=CH&code_challenge_method=S256')


if __name__ == '__main__':
    unittest.main()
