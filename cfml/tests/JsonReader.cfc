/**
 * A small JSON reader for the tests, which keeps what deserializeJSON loses:
 * objects become ordered structs with their keys' case, integers become
 * java.math.BigInteger (so 12345678901234567890 survives), decimals
 * java.math.BigDecimal, strings stay strings ("007"), true/false are real
 * booleans, and null leaves the key out (or puts an undefined slot in an array).
 */
component output="false" {

    public any function parse(required string text) {
        variables.s = arguments.text;
        variables.n = len(arguments.text);
        variables.p = 1;
        var v = readValue();
        skipSpace();
        if (variables.p <= variables.n) {
            fail("trailing text");
        }
        return isNull(v) ? "" : v;
    }

    private void function fail(required string why) {
        throw(type = "JsonReader.Error", message = "JSON: #arguments.why# at character #variables.p#");
    }

    private string function peek() {
        return variables.p <= variables.n ? mid(variables.s, variables.p, 1) : "";
    }

    private void function skipSpace() {
        while (variables.p <= variables.n && listFind("32,9,10,13", asc(mid(variables.s, variables.p, 1)))) {
            variables.p++;
        }
    }

    private void function expect(required string c) {
        if (compare(peek(), arguments.c) != 0) {
            fail("expected '#arguments.c#'");
        }
        variables.p++;
    }

    private any function readValue() {
        skipSpace();
        var c = peek();
        if (compare(c, "{") == 0) {
            return readObject();
        }
        if (compare(c, "[") == 0) {
            return readArray();
        }
        if (compare(c, """") == 0) {
            return readString();
        }
        if (compare(mid(variables.s, variables.p, 4), "true") == 0) {
            variables.p += 4;
            return true;
        }
        if (compare(mid(variables.s, variables.p, 5), "false") == 0) {
            variables.p += 5;
            return false;
        }
        if (compare(mid(variables.s, variables.p, 4), "null") == 0) {
            variables.p += 4;
            return;
        }
        return readNumber();
    }

    private struct function readObject() {
        var out = [:];
        expect("{");
        skipSpace();
        if (peek() == "}") {
            variables.p++;
            return out;
        }
        while (true) {
            skipSpace();
            var key = readString();
            skipSpace();
            expect(":");
            var v = readValue();
            if (!isNull(v)) {
                out[key] = v;
            }
            skipSpace();
            if (peek() == ",") {
                variables.p++;
                continue;
            }
            expect("}");
            return out;
        }
    }

    private array function readArray() {
        var out = [];
        expect("[");
        skipSpace();
        if (peek() == "]") {
            variables.p++;
            return out;
        }
        var i = 0;
        while (true) {
            var v = readValue();
            i++;
            if (!isNull(v)) {
                out[i] = v;
            } else {
                arrayResize(out, i);
            }
            skipSpace();
            if (peek() == ",") {
                variables.p++;
                continue;
            }
            expect("]");
            return out;
        }
    }

    private string function readString() {
        expect("""");
        var sb = createObject("java", "java.lang.StringBuilder").init();
        while (true) {
            if (variables.p > variables.n) {
                fail("unterminated string");
            }
            var c = mid(variables.s, variables.p, 1);
            variables.p++;
            if (compare(c, """") == 0) {
                return sb.toString();
            }
            if (compare(c, "\") != 0) {
                sb.append(javacast("string", c));
                continue;
            }
            var e = mid(variables.s, variables.p, 1);
            variables.p++;
            switch (e) {
                case """": sb.append(javacast("string", """")); break;
                case "\": sb.append(javacast("string", "\")); break;
                case "/": sb.append(javacast("string", "/")); break;
                case "b": sb.appendCodePoint(javacast("int", 8)); break;
                case "f": sb.appendCodePoint(javacast("int", 12)); break;
                case "n": sb.appendCodePoint(javacast("int", 10)); break;
                case "r": sb.appendCodePoint(javacast("int", 13)); break;
                case "t": sb.appendCodePoint(javacast("int", 9)); break;
                case "u":
                    sb.appendCodePoint(javacast("int", inputBaseN(mid(variables.s, variables.p, 4), 16)));
                    variables.p += 4;
                    break;
                default:
                    fail("bad escape");
            }
        }
    }

    private any function readNumber() {
        var start = variables.p;
        while (variables.p <= variables.n && reFind("[-+0-9.eE]", mid(variables.s, variables.p, 1))) {
            variables.p++;
        }
        var t = mid(variables.s, start, variables.p - start);
        if (!len(t)) {
            fail("unexpected character");
        }
        if (reFind("^-?[0-9]+$", t)) {
            return createObject("java", "java.math.BigInteger").init(t);
        }
        return createObject("java", "java.math.BigDecimal").init(t);
    }
}
