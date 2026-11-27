/**
 * Sends one request with the JVM's own java.net.http.HttpClient (Java 11+),
 * instead of cfhttp.  Same contract as HttpTransport: send(req) returns
 * {status, text} and throws Membergate.Error when there is no answer.
 *
 * Its reason to exist is verifyTls = false, for a development site whose
 * certificate the JVM does not trust (a local CA, say): the certificate chain
 * is then not checked, though the host name still is.  Never use that against
 * a real site; better still, add your development CA to the JVM's truststore.
 * new Membergate(..., verifyTls = false) uses this transport.
 *
 * Every Java call goes through java.lang.reflect.Method on the public types:
 * CFML engines otherwise call the JDK's internal classes (jdk.internal.net.http),
 * which the Java module system refuses.
 */
component output="false" {

    public any function init(string userAgent = "membergate-api-cfml", boolean verifyTls = true) {
        variables.userAgent = arguments.userAgent;
        variables.verifyTls = arguments.verifyTls;
        variables.clients = {};
        variables.JArray = createObject("java", "java.lang.reflect.Array");
        variables.JClass = createObject("java", "java.lang.Class");
        return this;
    }

    private any function classFor(required string name) {
        switch (arguments.name) {
            case "long": return createObject("java", "java.lang.Long").TYPE;
            case "int": return createObject("java", "java.lang.Integer").TYPE;
        }
        return variables.JClass.forName(arguments.name);
    }

    /** target.name(args) - or a static call when target is "" - as declared on the public type cls. */
    private any function jcall(required any target, required string cls, required string name, array types = [], array args = []) {
        var t = variables.JArray.newInstance(classFor("java.lang.Class"), javacast("int", arrayLen(arguments.types)));
        var a = variables.JArray.newInstance(classFor("java.lang.Object"), javacast("int", arrayLen(arguments.args)));
        for (var i = 1; i <= arrayLen(arguments.types); i++) {
            variables.JArray.set(t, javacast("int", i - 1), classFor(arguments.types[i]));
            variables.JArray.set(a, javacast("int", i - 1), arguments.args[i]);
        }
        var m = classFor(arguments.cls).getMethod(arguments.name, t);
        if (isSimpleValue(arguments.target) && !len(arguments.target)) {
            return m.invoke(javacast("null", ""), a);
        }
        return m.invoke(arguments.target, a);
    }

    private any function seconds(required numeric n) {
        return jcall("", "java.time.Duration", "ofSeconds", ["long"], [javacast("long", arguments.n)]);
    }

    private any function httpClient(required numeric timeout) {
        var key = "t" & int(arguments.timeout);
        if (structKeyExists(variables.clients, key)) {
            return variables.clients[key];
        }
        var B = "java.net.http.HttpClient$Builder";
        var builder = jcall("", "java.net.http.HttpClient", "newBuilder");
        builder = jcall(builder, B, "connectTimeout", ["java.time.Duration"], [seconds(arguments.timeout)]);
        builder = jcall(builder, B, "followRedirects", ["java.net.http.HttpClient$Redirect"],
            [createObject("java", "java.net.http.HttpClient$Redirect").NEVER]);
        if (!variables.verifyTls) {
            var managers = variables.JArray.newInstance(classFor("javax.net.ssl.TrustManager"), javacast("int", 1));
            variables.JArray.set(managers, javacast("int", 0), createDynamicProxy(new TrustAllCertificates(), ["javax.net.ssl.X509TrustManager"]));
            var ctx = createObject("java", "javax.net.ssl.SSLContext").getInstance("TLS");
            ctx.init(javacast("null", ""), managers, javacast("null", ""));
            builder = jcall(builder, B, "sslContext", ["javax.net.ssl.SSLContext"], [ctx]);
        }
        variables.clients[key] = jcall(builder, B, "build");
        return variables.clients[key];
    }

    public struct function send(required struct req) {
        try {
            var UTF8 = createObject("java", "java.nio.charset.StandardCharsets").UTF_8;
            var RB = "java.net.http.HttpRequest$Builder";
            var uri = jcall("", "java.net.URI", "create", ["java.lang.String"], [javacast("string", arguments.req.url)]);
            var builder = jcall("", "java.net.http.HttpRequest", "newBuilder", ["java.net.URI"], [uri]);
            builder = jcall(builder, RB, "timeout", ["java.time.Duration"], [seconds(arguments.req.timeout)]);
            builder = jcall(builder, RB, "header", ["java.lang.String", "java.lang.String"], ["User-Agent", variables.userAgent]);
            for (var name in arguments.req.headers) {
                builder = jcall(builder, RB, "header", ["java.lang.String", "java.lang.String"],
                    [javacast("string", name), javacast("string", arguments.req.headers[name])]);
            }
            var P = "java.net.http.HttpRequest$BodyPublishers";
            var publisher = arguments.req.method == "GET"
                ? jcall("", P, "noBody")
                : jcall("", P, "ofString", ["java.lang.String", "java.nio.charset.Charset"], [javacast("string", arguments.req.body), UTF8]);
            builder = jcall(builder, RB, "method", ["java.lang.String", "java.net.http.HttpRequest$BodyPublisher"],
                [javacast("string", arguments.req.method), publisher]);
            var httpRequest = jcall(builder, RB, "build");
            var handler = jcall("", "java.net.http.HttpResponse$BodyHandlers", "ofString", ["java.nio.charset.Charset"], [UTF8]);
            var res = jcall(httpClient(arguments.req.timeout), "java.net.http.HttpClient", "send",
                ["java.net.http.HttpRequest", "java.net.http.HttpResponse$BodyHandler"], [httpRequest, handler]);
            var status = jcall(res, "java.net.http.HttpResponse", "statusCode");
            var text = jcall(res, "java.net.http.HttpResponse", "body");
            return {"status": val(status), "text": isNull(text) ? "" : toString(text)};
        } catch (any e) {
            throw(type = "Membergate.Error", message = "Could not reach #arguments.req.url#: #e.message#");
        }
    }
}
