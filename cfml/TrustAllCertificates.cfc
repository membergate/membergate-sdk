/**
 * An X509TrustManager that accepts any certificate chain, for
 * JavaHttpTransport with verifyTls = false (development sites only).
 */
component output="false" {

    public void function checkClientTrusted(any chain, any authType) {
    }

    public void function checkServerTrusted(any chain, any authType) {
    }

    public any function getAcceptedIssuers() {
        var JClass = createObject("java", "java.lang.Class");
        return createObject("java", "java.lang.reflect.Array").newInstance(JClass.forName("java.security.cert.X509Certificate"), javacast("int", 0));
    }
}
