/**
 * Request signing for the Membergate API.
 *
 * The server rebuilds each request in a canonical form and signs it the same
 * way, so these functions must match it byte for byte.  SDK/spec/signing-vectors.json
 * holds cases worked out by the server itself; tests/UnitTests.cfc checks every one.
 *
 * The rules, in short:
 *
 *   - Every argument travels as a string.  valuesToWire() does the converting:
 *     booleans become "true"/"false", numbers their decimal form, arrays and
 *     structs a compact JSON string; null is left out.  Strings are sent as
 *     they are, so "007" stays "007".
 *   - Names must be unique ignoring case and made of letters, digits, "_",
 *     "-" and ".".
 *   - Canonical form: {"name":"value",...} - names sorted by their lower-case
 *     form, values exactly as sent (no escaping), or {} when there are none.
 *     Query values are signed percent-encoded, as they appear in the URL;
 *     body values as they are once the JSON is read.
 *   - Signing key: HMAC-SHA256 chained over timestamp, HTTP method, component
 *     and API method, starting from "MGAPI" + secret key.  Each step's key is
 *     the previous step's upper-case hex digest, used as text.
 *   - String to sign: HMACSHA256, timestamp, HTTP method, component, API
 *     method, SHA-256 of the canonical query, SHA-256 of the canonical body -
 *     joined with a line feed.  Digests are upper-case hex.
 */
component output="false" {

    variables.ALGORITHM = "HMACSHA256";
    variables.NAME_PATTERN = "^[A-Za-z0-9_.-]+$";

    public any function init() {
        // Control characters as JSON escapes (chr(0) is empty in some engines).
        variables.controls = [];
        var decoder = createObject("java", "java.net.URLDecoder");
        var named = {"8": "\b", "9": "\t", "10": "\n", "12": "\f", "13": "\r"};
        for (var i = 0; i <= 31; i++) {
            var hex = uCase(right("0" & formatBaseN(i, 16), 2));
            var esc = structKeyExists(named, i) ? named[i] : "\u00" & hex;
            arrayAppend(variables.controls, {"char": decoder.decode("%" & hex, "UTF-8"), "escape": esc});
        }
        variables.controlPattern = "[" & variables.controls[2]["char"] & "-" & variables.controls[32]["char"] & "]";
        variables.nul = variables.controls[1]["char"];
        return this;
    }

    /* ---------------------------------------------------------------- values */

    /** The Java class name of a value, or "" when it has none. */
    public string function className(any value) {
        try {
            return arguments.value.getClass().getName();
        } catch (any e) {
            return "";
        }
    }

    /** TRUE for a real boolean (not the strings "true", "yes" and so on). */
    public boolean function isRealBoolean(any value) {
        if (!isSimpleValue(arguments.value)) {
            return false;
        }
        var cls = className(arguments.value);
        return right(cls, 7) == "Boolean";
    }

    /** TRUE for a real number (not a string of digits). */
    public boolean function isRealNumber(any value) {
        if (!isSimpleValue(arguments.value) || isRealBoolean(arguments.value)) {
            return false;
        }
        var cls = className(arguments.value);
        if (cls == "java.lang.String" || cls == "") {
            return false;
        }
        return isInstanceOf(arguments.value, "java.lang.Number");
    }

    /** A number in its decimal form: 12 -> "12", 3.0 -> "3", 1.5 -> "1.5". */
    public string function numberText(any value) {
        var cls = className(arguments.value);
        if (listFind("java.lang.Integer,java.lang.Long,java.lang.Short,java.lang.Byte,java.math.BigInteger", cls)) {
            return arguments.value.toString();
        }
        if (cls == "java.math.BigDecimal") {
            return arguments.value.toPlainString();
        }
        var d = javacast("double", arguments.value);
        var BigDecimal = createObject("java", "java.math.BigDecimal");
        try {
            return BigDecimal.valueOf(d).stripTrailingZeros().toPlainString();
        } catch (any e) {
            return toString(arguments.value); // NaN, infinity
        }
    }

    /** One argument value as the string that is sent. Check isNull() before calling: null is not sent. */
    public string function toWire(any value) {
        if (isRealBoolean(arguments.value)) {
            return arguments.value ? "true" : "false";
        }
        if (isRealNumber(arguments.value)) {
            return numberText(arguments.value);
        }
        if (isArray(arguments.value) || isStruct(arguments.value)) {
            return toJson(arguments.value);
        }
        return toString(arguments.value);
    }

    /** The names of a struct or Java map, as stored. */
    public array function keysOf(required any fields) {
        if (left(className(arguments.fields), 10) == "java.util.") {
            var out = [];
            var it = arguments.fields.keySet().iterator();
            while (it.hasNext()) {
                arrayAppend(out, toString(it.next()));
            }
            return out;
        }
        return structKeyArray(arguments.fields);
    }

    /** One value of a struct or Java map; missing or null gives the default. */
    public any function valueOf(required any fields, required string name) {
        if (left(className(arguments.fields), 10) == "java.util.") {
            var v = arguments.fields.get(arguments.name);
            if (isNull(v)) {
                return;
            }
            return v;
        }
        if (!structKeyExists(arguments.fields, arguments.name)) {
            return;
        }
        var w = arguments.fields[arguments.name];
        if (isNull(w)) {
            return;
        }
        return w;
    }

    /** Checks an argument name; throws Membergate.ArgumentError. */
    public void function checkName(required string name) {
        if (!reFind(variables.NAME_PATTERN, arguments.name)) {
            throw(type = "Membergate.ArgumentError", message = "Argument names may use letters, digits, ""_"", ""-"" and ""."" only: '#arguments.name#'");
        }
    }

    /** {name: value} -> ordered {name: string}, checking the names. Null values are left out. */
    public struct function valuesToWire(any fields = {}) {
        var out = [:];
        var seen = {};
        for (var name in keysOf(arguments.fields)) {
            checkName(name);
            var low = lCase(name);
            if (structKeyExists(seen, low)) {
                throw(type = "Membergate.ArgumentError", message = "Arguments '#seen[low]#' and '#name#' differ only in case; the API treats them as one.");
            }
            seen[low] = name;
            var value = valueOf(arguments.fields, name);
            if (!isNull(value)) {
                out[name] = toWire(value);
            }
        }
        return out;
    }

    /** Names sorted by their lower-case form, ordinal. */
    public array function sortNames(required array names) {
        var out = duplicate(arguments.names);
        arraySort(out, function (a, b) {
            var c = compare(lCase(a), lCase(b));
            return c == 0 ? compare(a, b) : c;
        });
        return out;
    }

    /** The server's canonical form of a set of fields (already strings). */
    public string function canonical(struct fields = {}) {
        var names = sortNames(structKeyArray(arguments.fields));
        if (!arrayLen(names)) {
            return "{}";
        }
        var parts = [];
        for (var name in names) {
            arrayAppend(parts, """" & name & """:""" & arguments.fields[name] & """");
        }
        return "{" & arrayToList(parts, ",") & "}";
    }

    /** RFC 3986 percent-encoding: A-Z a-z 0-9 - . _ ~ stay, everything else is %XX of UTF-8. */
    public string function encodeComponent(required string value) {
        if (reFind("^[A-Za-z0-9._~-]*$", arguments.value)) {
            return arguments.value;
        }
        // URLEncoder is form encoding; three fixes make it RFC 3986.
        var s = createObject("java", "java.net.URLEncoder").encode(javacast("string", arguments.value), "UTF-8");
        s = replace(s, "+", "%20", "all");
        s = replace(s, "*", "%2A", "all");
        s = replace(s, "%7E", "~", "all");
        return s;
    }

    /** {queryString, encoded}: encoded is {name: percent-encoded value} - what is signed. */
    public struct function encodeQuery(struct fields = {}) {
        var encoded = [:];
        var parts = [];
        for (var name in sortNames(structKeyArray(arguments.fields))) {
            encoded[name] = encodeComponent(arguments.fields[name]);
            arrayAppend(parts, name & "=" & encoded[name]);
        }
        return {"queryString": arrayToList(parts, "&"), "encoded": encoded};
    }

    /* ------------------------------------------------------------------ JSON */

    /** A string as a JSON string literal; only quote, backslash and control characters are escaped. */
    public string function jsonString(required string value) {
        var s = replace(arguments.value, "\", "\\", "all");
        s = replace(s, """", "\""", "all");
        if (reFind(variables.controlPattern, s) || find(variables.nul, s)) {
            for (var c in variables.controls) {
                s = replace(s, c["char"], c["escape"], "all");
            }
        }
        return """" & s & """";
    }

    /**
     * Compact JSON for an argument value.  Unlike serializeJSON, strings stay
     * strings ("007" is "007"), real numbers and booleans are written as such,
     * and struct keys keep the case they were stored with.
     */
    public string function toJson(any value) {
        if (isNull(arguments.value)) {
            return "null";
        }
        if (isArray(arguments.value)) {
            var items = [];
            var n = arrayLen(arguments.value);
            for (var i = 1; i <= n; i++) {
                if (arrayIsDefined(arguments.value, i)) {
                    arrayAppend(items, toJson(arguments.value[i]));
                } else {
                    arrayAppend(items, "null");
                }
            }
            return "[" & arrayToList(items, ",") & "]";
        }
        if (isStruct(arguments.value)) {
            var pairs = [];
            for (var key in keysOf(arguments.value)) {
                var v = valueOf(arguments.value, key);
                arrayAppend(pairs, jsonString(key) & ":" & (isNull(v) ? "null" : toJson(v)));
            }
            return "{" & arrayToList(pairs, ",") & "}";
        }
        if (isRealBoolean(arguments.value)) {
            return arguments.value ? "true" : "false";
        }
        if (isRealNumber(arguments.value)) {
            return numberText(arguments.value);
        }
        return jsonString(toString(arguments.value));
    }

    /** The body as sent: a compact JSON object of string values, in the order given. */
    public string function bodyJson(struct fields = {}) {
        var pairs = [];
        for (var name in structKeyArray(arguments.fields)) {
            arrayAppend(pairs, jsonString(name) & ":" & jsonString(arguments.fields[name]));
        }
        return "{" & arrayToList(pairs, ",") & "}";
    }

    /* --------------------------------------------------------------- signing */

    public string function sha256Hex(required string text) {
        return uCase(hash(arguments.text, "SHA-256", "utf-8"));
    }

    public string function hmacHex(required string key, required string message) {
        return uCase(hmac(arguments.message, arguments.key, "HMACSHA256", "utf-8"));
    }

    /** UTC, to the second: 2026-11-27T14:05:09 */
    public string function timestamp() {
        return left(createObject("java", "java.time.Instant").now().toString(), 19);
    }

    public string function signingKey(required string secretKey, required string ts, required string httpMethod, required string component, required string apiMethod) {
        var key = "MGAPI" & arguments.secretKey;
        for (var part in [arguments.ts, uCase(arguments.httpMethod), arguments.component, arguments.apiMethod]) {
            key = hmacHex(key, part);
        }
        return key;
    }

    public string function stringToSign(required string ts, required string httpMethod, required string component, required string apiMethod, required string canonicalQuery, required string canonicalBody) {
        return arrayToList([
            variables.ALGORITHM, arguments.ts, uCase(arguments.httpMethod), arguments.component, arguments.apiMethod,
            sha256Hex(arguments.canonicalQuery), sha256Hex(arguments.canonicalBody)
        ], chr(10));
    }

    public string function sign(required string secretKey, required string ts, required string httpMethod, required string component, required string apiMethod, required string canonicalQuery, required string canonicalBody) {
        var key = signingKey(arguments.secretKey, arguments.ts, arguments.httpMethod, arguments.component, arguments.apiMethod);
        return hmacHex(key, stringToSign(arguments.ts, arguments.httpMethod, arguments.component, arguments.apiMethod, arguments.canonicalQuery, arguments.canonicalBody));
    }

    /* ---------------------------------------------------------------- random */

    /** n random bytes as lower-case hex (secure random, via generateSecretKey). */
    public string function randomHex(numeric bytes = 8) {
        var hex = "";
        while (len(hex) < arguments.bytes * 2) {
            hex &= binaryEncode(binaryDecode(generateSecretKey("AES"), "base64"), "hex");
        }
        return lCase(left(hex, arguments.bytes * 2));
    }
}
