/**
 * The SDK without a network: every signing vector, arguments, the request it
 * would send (through a stub transport), reading answers, and hosted sign-in.
 */
component extends="Suite" output="false" {

    private any function makeClient(any transport, boolean nonce = true) {
        return sdk("Membergate").init(siteUrl = "https://example.com/", publicKey = "PUB", secretKey = "SECRET",
            nonce = arguments.nonce, transport = structKeyExists(arguments, "transport") ? arguments.transport : new StubTransport());
    }

    /* ------------------------------------------------------------- vectors */

    public void function testVectors() {
        var vectors = new JsonReader().parse(fileRead(variables.vectorsPath, "utf-8")).vectors;
        assertTrue(arrayLen(vectors) > 0, "no vectors");
        var sg = sdk("Signing").init();
        for (var v in vectors) {
            subtest("vector: " & v.name, function () {
                var i = v.input;
                var e = v.expected;
                var q = sg.valuesToWire(i.query);
                if (structKeyExists(i, "nonce")) {
                    q["mgnonce"] = i.nonce;
                }
                var b = sg.valuesToWire(i.body);
                assertFields(e.query_wire, q, "query_wire");
                assertFields(e.body_wire, b, "body_wire");
                var enc = sg.encodeQuery(q);
                assertEqual(e.query_string, enc.queryString, "query_string");
                var cq = sg.canonical(enc.encoded);
                var cb = sg.canonical(b);
                assertEqual(e.canonical_query, cq, "canonical_query");
                assertEqual(e.canonical_body, cb, "canonical_body");
                assertEqual(e.body_json, i.http_method == "GET" ? "" : sg.bodyJson(b), "body_json");
                assertEqual(e.signing_key, sg.signingKey(i.secret_key, i.timestamp, i.http_method, i.component, i.api_method), "signing_key");
                assertEqual(e.string_to_sign, sg.stringToSign(i.timestamp, i.http_method, i.component, i.api_method, cq, cb), "string_to_sign");
                assertEqual(e.signature, sg.sign(i.secret_key, i.timestamp, i.http_method, i.component, i.api_method, cq, cb), "signature");
                // And the same through the client, as it would go on the wire.
                var stub = new StubTransport();
                var mg = sdk("Membergate").init(siteUrl = "https://example.com", publicKey = "PUB", secretKey = i.secret_key, transport = stub);
                mg.request(i.http_method, i.component, i.api_method, i.query, i.body, i.timestamp,
                    structKeyExists(i, "nonce") ? i.nonce : false);
                var sent = stub.last();
                assertEqual(e.signature, sent.headers.signature, "client signature");
                assertEqual("https://example.com/api/request.cfm" & (len(e.query_string) ? "?" & e.query_string : ""), sent.url, "client url");
                assertEqual(e.body_json, sent.body, "client body");
            });
        }
    }

    /* --------------------------------------------------------------- names */

    public void function testCaseDuplicatesRefused() {
        var m = createObject("java", "java.util.LinkedHashMap").init();
        m.put("Page", 1);
        m.put("page", 2);
        var sg = sdk("Signing").init();
        assertThrows(function () { sg.valuesToWire(m); }, "Membergate.ArgumentError");
    }

    public void function testBadNamesRefused() {
        var sg = sdk("Signing").init();
        for (var bad in ["a b", "a,b", "a=b", "", "caf" & chr(233)]) {
            var s = createObject("java", "java.util.LinkedHashMap").init();
            s.put(bad, 1);
            assertThrows(function () { sg.valuesToWire(s); }, "Membergate.ArgumentError", "name '" & bad & "'");
        }
    }

    public void function testNullLeftOut() {
        var m = createObject("java", "java.util.LinkedHashMap").init();
        m.put("a", javacast("null", ""));
        m.put("b", "");
        var w = sdk("Signing").init().valuesToWire(m);
        assertFields({"b": ""}, w);
    }

    public void function testToWire() {
        var sg = sdk("Signing").init();
        assertEqual("true", sg.toWire(true));
        assertEqual("false", sg.toWire(false));
        assertEqual("YES", sg.toWire("YES"), "a string stays a string");
        assertEqual("12", sg.toWire(12));
        assertEqual("3", sg.toWire(3.0));
        assertEqual("1.5", sg.toWire(1.5));
        assertEqual("2", sg.toWire(1 + 1));
        assertEqual("007", sg.toWire("007"));
        assertEqual("12345678901234567890", sg.toWire(createObject("java", "java.math.BigInteger").init("12345678901234567890")));
        var nested = [:];
        nested["questionId"] = "5";
        nested["n"] = 1;
        nested["ok"] = true;
        nested["list"] = ["6", 7, false];
        assertEqual('[{"questionId":"5","n":1,"ok":true,"list":["6",7,false]}]', sg.toWire([nested]));
    }

    public void function testJsonEscapes() {
        var sg = sdk("Signing").init();
        var nul = createObject("java", "java.net.URLDecoder").decode("%00", "UTF-8");
        assertEqual('"a\"b\\c\nd\te\u0001f\u0000/' & chr(233) & '"', sg.jsonString('a"b\c' & chr(10) & 'd' & chr(9) & 'e' & chr(1) & 'f' & nul & '/' & chr(233)));
    }

    public void function testPercentEncoding() {
        var sg = sdk("Signing").init();
        assertEqual("aZ09-._~", sg.encodeComponent("aZ09-._~"));
        assertEqual("%2A%20%2B%2F%3D%26%25", sg.encodeComponent("* +/=&%"));
        var emoji = createObject("java", "java.lang.StringBuilder").init().appendCodePoint(javacast("int", 128512)).toString();
        assertEqual("caf%C3%A9%F0%9F%98%80", sg.encodeComponent("caf" & chr(233) & emoji));
    }

    public void function testTimestampShape() {
        assertTrue(reFind("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$", sdk("Signing").init().timestamp()), "timestamp shape");
    }

    /* ----------------------------------------------------------- arguments */

    public void function testHttpsOnly() {
        assertThrows(function () { sdk("Membergate").init(siteUrl = "http://example.com", publicKey = "P", secretKey = "S"); }, "Membergate.ArgumentError");
    }

    public void function testMissingRequired() {
        var mg = makeClient();
        assertThrows(function () { mg.member.validateMemberLogin(userid = "x"); }, "Membergate.ArgumentError");
    }

    public void function testRequiredNull() {
        var mg = makeClient();
        assertThrows(function () { mg.member.validateMemberLogin(userid = "x", password = javacast("null", "")); }, "Membergate.ArgumentError");
    }

    public void function testOneOf() {
        var mg = makeClient();
        assertThrows(function () { mg.member.createSignInLink(); }, "Membergate.ArgumentError", "none");
        assertThrows(function () { mg.member.createSignInLink(member_number = 1, memberuuid = "X"); }, "Membergate.ArgumentError", "both");
        mg.member.createSignInLink(memberuuid = "X");
    }

    public void function testTypeChecked() {
        var mg = makeClient();
        assertThrows(function () { mg.cfmbb.getThreads(forumID = "1", page = "first"); }, "Membergate.ArgumentError", "integer string");
        assertThrows(function () { mg.cfmbb.getThreads(forumID = "1", page = 1.5); }, "Membergate.ArgumentError", "integer 1.5");
        assertThrows(function () { mg.cfmbb.getThreads(forumID = "1", page = true); }, "Membergate.ArgumentError", "integer boolean");
        assertThrows(function () { mg.cfmbb.getThreads(forumID = true, page = 1); }, "Membergate.ArgumentError", "string boolean");
        assertThrows(function () { mg.cfmbb.getThreads(forumID = ["1"], page = 1); }, "Membergate.ArgumentError", "string array");
        assertThrows(function () { mg.member.validateMemberLogin(userid = "x", password = "y", recordLogin = "maybe"); }, "Membergate.ArgumentError", "boolean");
        mg.cfmbb.getThreads(forumID = 1, page = "2");
        mg.member.validateMemberLogin(userid = "x", password = "y", recordLogin = "no");
    }

    public void function testExtraPositionalRefused() {
        var mg = makeClient();
        assertThrows(function () { mg.member.validateMemberLogin("x", "y", true, "extra"); }, "Membergate.ArgumentError");
    }

    public void function testDeclaredNameKeepsSpecCase() {
        // CFML argument names ignore case: UserID= is the userid argument, and it
        // is sent under the spec's spelling.
        var stub = new StubTransport();
        var mg = makeClient(stub);
        mg.member.validateMemberLogin(UserID = "x", PASSWORD = "y");
        assertTrue(find('"userid":"x"', stub.last().body) && find('"password":"y"', stub.last().body), stub.last().body);
    }

    public void function testArgumentCollection() {
        var stub = new StubTransport();
        var mg = makeClient(stub);
        mg.member.validateMemberLogin(argumentCollection = {"userid": "x", "password": "y", "customField": "z"});
        assertEqual('{"userid":"x","password":"y","customField":"z"}', stub.last().body);
    }

    /* ------------------------------------------------------------- sending */

    public void function testGet() {
        var stub = new StubTransport();
        var mg = makeClient(stub);
        var r = mg.cfmbb.getThreads(forumID = 3, page = 1);
        var req = stub.last();
        assertEqual("GET", req.method);
        assertTrue(reFind("^https://example\.com/api/request\.cfm\?forumID=3&mgnonce=[0-9a-f]{16}&page=1$", req.url), req.url);
        assertEqual("", req.body);
        assertEqual("PUB", req.headers.publickey);
        assertEqual("cfmbb", req.headers.component);
        assertEqual("getThreads", req.headers.method);
        assertTrue(!structKeyExists(req.headers, "Content-Type"), "no Content-Type on GET");
        assertTrue(r.ok, "ok");
        assertEqual(1, r.data.a);
        assertEqual(200, r.status);
        assertEqual(200, r.httpStatus);
    }

    public void function testExtraGoesToQueryOnGet() {
        var stub = new StubTransport();
        var mg = makeClient(stub, false);
        mg.cfmbb.getThreads(forumID = 3, page = 1, sortOrder = "new");
        assertEqual("https://example.com/api/request.cfm?forumID=3&page=1&sortOrder=new", stub.last().url);
    }

    public void function testSignatureMatchesSigning() {
        var stub = new StubTransport();
        var mg = makeClient(stub);
        mg.request("PATCH", "member", "updateMemberEmail", {"memberuuid": "U-1"}, {"email": "a@b.c"}, "2026-11-27T00:00:00", "n1");
        var req = stub.last();
        var sg = sdk("Signing").init();
        var cq = sg.canonical({"memberuuid": "U-1", "mgnonce": "n1"});
        var cb = sg.canonical({"email": "a@b.c"});
        assertEqual(sg.sign("SECRET", "2026-11-27T00:00:00", "PATCH", "member", "updateMemberEmail", cq, cb), req.headers.signature);
        assertEqual('{"email":"a@b.c"}', req.body);
        assertEqual("application/json; charset=utf-8", req.headers["Content-Type"]);
        assertEqual("2026-11-27T00:00:00", req.headers.timestamp);
        assertEqual("https://example.com/api/request.cfm?memberuuid=U-1&mgnonce=n1", req.url);
    }

    public void function testJsonArgument() {
        var stub = new StubTransport();
        var mg = makeClient(stub);
        mg.lms.answerQuiz(memberUUID = "M", courseID = 1, lessonID = 2, quizID = 3, answers = [{"questionId": "1", "value": "a"}], complete = true);
        var body = stub.last().body;
        assertTrue(find('"answers":"[{\"questionId\":\"1\",\"value\":\"a\"}]"', body) || find('"answers":"[{\"value\":\"a\",\"questionId\":\"1\"}]"', body), body);
        assertTrue(find('"complete":"true"', body), body);
        assertTrue(find('"courseID":"1"', body), body);
        assertTrue(find('{"memberUUID":"M","courseID":"1","lessonID":"2","quizID":"3","answers":', body) == 1, "body order: " & body);
    }

    public void function testNonceOff() {
        var stub = new StubTransport();
        var mg = makeClient(stub, false);
        mg.api.validateAPI();
        assertEqual("https://example.com/api/request.cfm", stub.last().url);
    }

    public void function testNoncesDiffer() {
        var stub = new StubTransport();
        var mg = makeClient(stub);
        mg.api.validateAPI();
        mg.api.validateAPI();
        assertTrue(compare(stub.sent[1].url, stub.sent[2].url) != 0, "two nonces");
        assertTrue(compare(stub.sent[1].headers.signature, stub.sent[2].headers.signature) != 0, "two signatures");
    }

    public void function testMgnonceReserved() {
        var mg = makeClient();
        assertThrows(function () { mg.request("GET", "api", "validateAPI", {"MGNonce": "1"}); }, "Membergate.ArgumentError");
    }

    public void function testGetHasNoBody() {
        var mg = makeClient();
        assertThrows(function () { mg.request("GET", "api", "validateAPI", {}, {"a": "1"}); }, "Membergate.ArgumentError");
    }

    public void function testMethodsLimited() {
        var mg = makeClient();
        assertThrows(function () { mg.request("DELETE", "api", "validateAPI"); }, "Membergate.ArgumentError");
    }

    /* ----------------------------------------------------------- responses */

    public void function testRefusalIsAResponse() {
        var mg = makeClient(new StubTransport('{"error":true,"statuscode":401,"subcode":101,"message":"Invalid Login"}', 401));
        var r = mg.member.validateMemberLogin(userid = "x", password = "y");
        assertTrue(!r.ok, "not ok");
        assertEqual(401, r.status);
        assertEqual(101, r.subcode);
        assertEqual("Invalid Login", r.message);
        assertEqual(401, r.httpStatus);
    }

    public void function testNotTheApi() {
        var mg = makeClient(new StubTransport("<html>Bad gateway</html>", 502));
        assertThrows(function () { mg.api.validateAPI(); }, "Membergate.Error");
    }

    public void function testTransportFailure() {
        var mg = makeClient(new StubTransport(fail = true));
        assertThrows(function () { mg.api.validateAPI(); }, "Membergate.Error");
    }

    public void function testResponseShapes() {
        var mg = makeClient();
        var r = mg.parseResponse(200, '{"StatusCode":"200","Error":"NO","Data":"[1,2]"}');
        assertTrue(r.ok, "ok");
        assertEqual(2, arrayLen(r.data));
        assertEqual("", r.subcode);
        r = mg.parseResponse(200, '{"statuscode":200,"error":"YES","message":"x"}');
        assertTrue(!r.ok, "error YES");
        r = mg.parseResponse(500, '{"error":false}');
        assertTrue(r.ok, "error false wins");
        assertEqual(500, r.status);
        r = mg.parseResponse(200, '{"statuscode":403,"data":"{\"a\":\"b\"}"}');
        assertTrue(!r.ok, "403 without error");
        assertEqual("b", r.data.a);
        r = mg.parseResponse(200, '{"statuscode":200,"data":"[not json"}');
        assertEqual("[not json", r.data);
        assertThrows(function () { mg.parseResponse(200, '{"hello":1}'); }, "Membergate.Error", "no statuscode or error");
        assertThrows(function () { mg.parseResponse(200, '[1]'); }, "Membergate.Error", "not an object");
        assertThrows(function () { mg.parseResponse(200, ''); }, "Membergate.Error", "empty");
    }

    /* ------------------------------------------------------ hosted sign-in */

    public void function testPkce() {
        var pair = makeClient().pkcePair();
        assertTrue(len(pair.verifier) >= 43 && len(pair.verifier) <= 128, "verifier length " & len(pair.verifier));
        assertTrue(reFind("^[A-Za-z0-9_-]+$", pair.verifier), "verifier characters");
        assertTrue(!find("=", pair.challenge), "challenge has no padding");
        var hosted = sdk("HostedSignIn").init();
        assertEqual(hosted.challengeFor(pair.verifier), pair.challenge);
        // RFC 7636 appendix B
        assertEqual("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", hosted.challengeFor("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"));
        assertTrue(compare(pair.verifier, makeClient().pkcePair().verifier) != 0, "verifiers differ");
    }

    public void function testSignInUrl() {
        var expected = "https://example.com/members/connect.cfm?app=APP&return=myapp%3A%2F%2Fcb&state=s+1&code_challenge=CH&code_challenge_method=S256";
        assertEqual(expected, sdk("HostedSignIn").init().signInUrl("https://example.com/", "APP", "myapp://cb", "s 1", "CH"));
        assertEqual(expected, makeClient().signInUrl("APP", "myapp://cb", "s 1", "CH"));
        assertEqual("https://example.com/members/connect.cfm?app=APP&return=x&state=s", makeClient().signInUrl("APP", "x", "s"));
    }
}
