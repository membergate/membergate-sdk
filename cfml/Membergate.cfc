/**
 * The Membergate API client: signing, sending and reading the answer.
 *
 *     mg = new Membergate(siteUrl = "https://www.example.com", publicKey = "...", secretKey = "...");
 *     r = mg.member.validateMemberLogin(userid = "jdoe", password = "...");
 *     if (r.ok) {
 *         writeOutput(r.data.member_number);
 *     } else {
 *         writeOutput(r.status & "/" & r.subcode & " " & r.message);
 *     }
 *
 * Every call returns a struct {ok, status, subcode, message, data, httpStatus, raw}.
 * An answer from the API - including a refusal such as 401 for a wrong
 * password - is a struct with ok false; only a failure to reach the API, or an
 * answer that is not the API's, throws Membergate.Error.  An argument the SDK
 * cannot send throws Membergate.ArgumentError before anything is sent.
 *
 * The components (mg.api, mg.member, mg.content, mg.cfmbb, mg.lms, mg.app,
 * mg.bettyai) are generated from SDK/spec/membergate-api.json into components/.
 */
component output="false" {

    this.VERSION = "1.0.1";

    /**
     * siteUrl: the site's address, https only.  timeout: seconds.  nonce: add a
     * random mgnonce to every call so identical calls in the same second differ
     * (the server accepts each signature once).  verifyTls: false skips the
     * certificate check, for a development site only (it sends with
     * JavaHttpTransport, as cfhttp cannot skip it).  transport: any object with
     * send(req) returning {status, text}; the default sends with cfhttp.
     */
    public any function init(required string siteUrl, required string publicKey, required string secretKey,
                             numeric timeout = 30, boolean nonce = true, boolean verifyTls = true, any transport) {
        var site = reReplace(trim(arguments.siteUrl), "/+$", "");
        if (lCase(left(site, 8)) != "https://") {
            throw(type = "Membergate.ArgumentError", message = "The API only answers over https.");
        }
        this.siteUrl = site;
        this.endpoint = site & "/api/request.cfm";
        this.publicKey = arguments.publicKey;
        this.timeout = arguments.timeout;
        this.nonce = arguments.nonce;
        variables.secretKey = arguments.secretKey;
        variables.signing = new Signing();
        variables.hosted = new HostedSignIn();
        if (structKeyExists(arguments, "transport") && !isNull(arguments.transport)) {
            variables.transport = arguments.transport;
        } else if (!arguments.verifyTls) {
            variables.transport = new JavaHttpTransport("membergate-api-cfml/" & this.VERSION, false);
        } else {
            variables.transport = new HttpTransport("membergate-api-cfml/" & this.VERSION);
        }
        new components.Registry().attach(this);
        return this;
    }

    /** The signing functions this client uses. */
    public any function getSigning() {
        return variables.signing;
    }

    /**
     * One signed call.  query and body are {name: value}; values are converted
     * with Signing.toWire.  Give struct keys in quotes ({"forumID": 3}) or with
     * bracket notation: unquoted keys are upper-cased by Adobe ColdFusion.
     * timestamp and nonce are for tests: "" means now / a random one.
     */
    public struct function request(required string httpMethod, required string component, required string apiMethod,
                                   any query = {}, any body = {}, string timestamp = "", any nonce = "") {
        var http = uCase(arguments.httpMethod);
        if (!listFind("GET,POST,PATCH", http)) {
            throw(type = "Membergate.ArgumentError", message = "The API takes GET, POST and PATCH only.");
        }
        var q = variables.signing.valuesToWire(arguments.query);
        var b = variables.signing.valuesToWire(arguments.body);
        if (http == "GET" && !structIsEmpty(b)) {
            throw(type = "Membergate.ArgumentError", message = "A GET call has no body; send its arguments in the query.");
        }
        // Every signature is accepted once, and the timestamp is to the second:
        // a random value in the query makes two identical calls in the same
        // second two different requests.  The API ignores it.
        if (structKeyExists(q, "mgnonce") || structKeyExists(b, "mgnonce")) {
            throw(type = "Membergate.ArgumentError", message = """mgnonce"" is the SDK's own argument.");
        }
        var n = "";
        if (variables.signing.isRealBoolean(arguments.nonce)) {
            n = arguments.nonce ? variables.signing.randomHex(8) : "";
        } else if (len(arguments.nonce)) {
            n = arguments.nonce;
        } else if (this.nonce) {
            n = variables.signing.randomHex(8);
        }
        if (len(n)) {
            q["mgnonce"] = n;
        }
        var encoded = variables.signing.encodeQuery(q);
        var ts = len(arguments.timestamp) ? arguments.timestamp : variables.signing.timestamp();
        var canonicalQuery = variables.signing.canonical(encoded.encoded);
        var canonicalBody = variables.signing.canonical(b);
        var signature = variables.signing.sign(variables.secretKey, ts, http, arguments.component, arguments.apiMethod, canonicalQuery, canonicalBody);
        var headers = [:];
        headers["publickey"] = this.publicKey;
        headers["timestamp"] = ts;
        headers["component"] = arguments.component;
        headers["method"] = arguments.apiMethod;
        headers["signature"] = signature;
        headers["Accept"] = "application/json";
        var text = "";
        if (http != "GET") {
            text = variables.signing.bodyJson(b);
            headers["Content-Type"] = "application/json; charset=utf-8";
        }
        var req = {
            "method": http,
            "url": this.endpoint & (len(encoded.queryString) ? "?" & encoded.queryString : ""),
            "headers": headers,
            "body": text,
            "timeout": this.timeout
        };
        var answer = variables.transport.send(req);
        return parseResponse(answer.status, answer.text);
    }

    /**
     * Calls one API method from its description (the generated components use
     * this).  def is {component, method, http, args: [{name, in, required, type}],
     * oneOf: [[names]]}; values is the method's arguments scope or a struct.
     * Arguments the description does not name are sent too (query for GET,
     * body otherwise).
     */
    public struct function callApi(required struct def, required any values) {
        var key = arguments.def.component & "." & arguments.def.method;
        var query = [:];
        var body = [:];
        var known = {};
        for (var a in arguments.def.args) {
            known[lCase(a.name)] = a.name;
        }
        for (var a in arguments.def.args) {
            var value = variables.signing.valueOf(arguments.values, a.name);
            if (isNull(value)) {
                if (a.required) {
                    throw(type = "Membergate.ArgumentError", message = "#key# needs #a.name#");
                }
                continue;
            }
            checkValue(a.type, a.name, value);
            if (a["in"] == "query") {
                query[a.name] = value;
            } else {
                body[a.name] = value;
            }
        }
        for (var group in arguments.def.oneOf) {
            var given = 0;
            for (var name in group) {
                if (!isNull(variables.signing.valueOf(arguments.values, name))) {
                    given++;
                }
            }
            if (given != 1) {
                throw(type = "Membergate.ArgumentError", message = "#key# needs exactly one of #arrayToList(group, ', ')#");
            }
        }
        for (var name in variables.signing.keysOf(arguments.values)) {
            // CFML argument names ignore case, so UserID= and userid= are one
            // argument: a declared name is always sent as the spec spells it.
            if (structKeyExists(known, lCase(name))) {
                continue;
            }
            if (isNumeric(name)) {
                throw(type = "Membergate.ArgumentError", message = "#key#: pass any extra arguments by name.");
            }
            var extra = variables.signing.valueOf(arguments.values, name);
            if (isNull(extra)) {
                continue;
            }
            if (arguments.def.http == "GET") {
                query[name] = extra;
            } else {
                body[name] = extra;
            }
        }
        return this.request(arguments.def.http, arguments.def.component, arguments.def.method, query, body);
    }

    /** Checks a value against the spec's type (string, integer, boolean, json); throws Membergate.ArgumentError. */
    public void function checkValue(required string kind, required string name, required any value) {
        var s = variables.signing;
        var v = arguments.value;
        var ok = false;
        switch (arguments.kind) {
            case "integer":
                if (s.isRealNumber(v)) {
                    ok = s.numberText(v) == reReplace(s.numberText(v), "[^0-9-]", "", "all");
                } else if (isSimpleValue(v) && !s.isRealBoolean(v)) {
                    ok = reFind("^-*[0-9]+$", trim(v)) > 0;
                }
                break;
            case "boolean":
                if (s.isRealBoolean(v)) {
                    ok = true;
                } else if (s.isRealNumber(v)) {
                    ok = s.numberText(v) == "0" || s.numberText(v) == "1";
                } else if (isSimpleValue(v)) {
                    ok = listFindNoCase("true,false,yes,no,1,0", v) > 0 && !find(",", v);
                }
                break;
            case "json":
                ok = true;
                break;
            default:
                ok = isSimpleValue(v) && !s.isRealBoolean(v);
        }
        if (!ok) {
            var shown = isSimpleValue(v) ? "'" & toString(v) & "'" : (isArray(v) ? "an array" : (isStruct(v) ? "a struct" : "an object"));
            throw(type = "Membergate.ArgumentError",
                  message = "#arguments.name# should be #(arguments.kind == 'integer' ? 'an ' : 'a ') & arguments.kind#, not #shown#");
        }
    }

    /** The API's answer as a response struct; throws Membergate.Error when it is not the API's. */
    public struct function parseResponse(required numeric httpStatus, required string text) {
        var body = "";
        if (len(trim(arguments.text)) && isJSON(arguments.text)) {
            try {
                body = deserializeJSON(arguments.text);
            } catch (any e) {
                body = "";
            }
        }
        if (!isStruct(body) || (!structKeyExists(body, "statuscode") && !structKeyExists(body, "error"))) {
            throw(type = "Membergate.Error", message = "The answer was not the API's JSON (HTTP #arguments.httpStatus#).",
                  errorCode = arguments.httpStatus, extendedInfo = left(arguments.text, 4000));
        }
        var data = structKeyExists(body, "data") ? body.data : "";
        if (isSimpleValue(data) && reFind("^[\[{]", data) && isJSON(data)) {
            try {
                data = deserializeJSON(data);
            } catch (any e) {
            }
        }
        var status = arguments.httpStatus;
        if (structKeyExists(body, "statuscode") && isSimpleValue(body.statuscode) && isNumeric(body.statuscode) && int(body.statuscode) != 0) {
            status = int(body.statuscode);
        }
        var ok = status >= 200 && status < 300;
        if (structKeyExists(body, "error") && isSimpleValue(body.error)) {
            var e = body.error;
            if (variables.signing.isRealBoolean(e)) {
                ok = !e;
            } else if (variables.signing.isRealNumber(e)) {
                ok = e == 0;
            } else {
                ok = !listFindNoCase("true,yes,1", trim(e));
            }
        }
        var subcode = "";
        if (structKeyExists(body, "subcode") && isSimpleValue(body.subcode) && isNumeric(body.subcode)) {
            subcode = int(body.subcode);
        }
        var message = structKeyExists(body, "message") && isSimpleValue(body.message) ? toString(body.message) : "";
        var out = [:];
        out["ok"] = ok;
        out["status"] = status;
        out["subcode"] = subcode;
        out["message"] = message;
        out["data"] = data;
        out["httpStatus"] = arguments.httpStatus;
        out["raw"] = body;
        return out;
    }

    /* ---------------------------------------------------------- hosted sign-in */

    /** {verifier, challenge} for hosted sign-in (RFC 7636, S256). */
    public struct function pkcePair() {
        return variables.hosted.pkcePair();
    }

    /** Where to send a member for hosted sign-in on this client's site. */
    public string function signInUrl(required string appId, required string returnUrl, required string state, string codeChallenge = "") {
        return variables.hosted.signInUrl(this.siteUrl, arguments.appId, arguments.returnUrl, arguments.state, arguments.codeChallenge);
    }
}
