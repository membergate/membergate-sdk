/**
 * A very small test harness, so the tests need nothing but the SDK.
 * Every public method whose name starts with "test" is a test; subtest()
 * records one result of its own.  results() lists them all.
 */
component output="false" {

    /** sdkPath: the SDK root as a dotted component path ("" when it is the webroot). */
    public any function init(string sdkPath = "", string vectorsPath = "") {
        variables.sdkPath = arguments.sdkPath;
        variables.vectorsPath = arguments.vectorsPath;
        variables.results = [];
        return this;
    }

    /** A new SDK object, by its name inside the SDK ("Membergate", "Signing"...). */
    public any function sdk(required string name) {
        return createObject("component", (len(variables.sdkPath) ? variables.sdkPath & "." : "") & arguments.name);
    }

    public array function run() {
        var names = [];
        for (var f in getMetadata(this).functions) {
            if (left(f.name, 4) == "test" && (!structKeyExists(f, "access") || f.access == "public")) {
                arrayAppend(names, f.name);
            }
        }
        arraySort(names, "textnocase");
        for (var name in names) {
            var before = arrayLen(variables.results);
            try {
                invoke(this, name);
                if (arrayLen(variables.results) == before) {
                    record(name, true, "");
                }
            } catch (any e) {
                record(name, false, e.message & (len(e.detail) ? " - " & e.detail : ""));
            }
        }
        return variables.results;
    }

    public void function record(required string name, required boolean passed, string detail = "") {
        arrayAppend(variables.results, {"name": arguments.name, "passed": arguments.passed, "detail": arguments.detail});
    }

    /** Runs fn() as a result of its own. */
    public void function subtest(required string name, required any fn) {
        try {
            arguments.fn();
            record(arguments.name, true);
        } catch (any e) {
            record(arguments.name, false, e.message & (len(e.detail) ? " - " & e.detail : ""));
        }
    }

    public void function fail(required string message) {
        throw(type = "Test.Failure", message = arguments.message);
    }

    public void function assertTrue(required any condition, string label = "expected true") {
        if (!arguments.condition) {
            fail(arguments.label);
        }
    }

    /** Exact (case-sensitive) string comparison. */
    public void function assertEqual(required any expected, required any actual, string label = "") {
        if (compare(toString(arguments.expected), toString(arguments.actual)) != 0) {
            fail((len(arguments.label) ? arguments.label & ": " : "") & "expected [" & show(arguments.expected) & "] got [" & show(arguments.actual) & "]");
        }
    }

    /** Two {name: string} structs with the same names (case and all) and values. */
    public void function assertFields(required struct expected, required struct actual, string label = "") {
        assertEqual(flatten(arguments.expected), flatten(arguments.actual), arguments.label);
    }

    public void function assertThrows(required any fn, required string type, string label = "") {
        try {
            arguments.fn();
        } catch (any e) {
            if (e.type == arguments.type) {
                return;
            }
            fail((len(arguments.label) ? arguments.label & ": " : "") & "threw #e.type# (#e.message#), not #arguments.type#");
        }
        fail((len(arguments.label) ? arguments.label & ": " : "") & "did not throw #arguments.type#");
    }

    private string function flatten(required struct fields) {
        var names = structKeyArray(arguments.fields);
        arraySort(names, function (a, b) { return compare(a, b); });
        var parts = [];
        for (var name in names) {
            arrayAppend(parts, name & "=" & arguments.fields[name]);
        }
        return arrayToList(parts, chr(1));
    }

    private string function show(required any value) {
        var s = toString(arguments.value);
        s = replace(s, chr(1), " | ", "all");
        s = replace(s, chr(10), "\n", "all");
        return s;
    }
}
