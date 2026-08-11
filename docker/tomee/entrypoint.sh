#!/bin/sh
#
# TomEE container entrypoint.
#
# Bridges container environment variables to the ${...} placeholders used in
# conf/tomee.xml, replacing the original application's proprietary
# properties-provider with standard TomEE property substitution:
#
#   1. messaging.* values are appended to conf/system.properties. TomEE loads
#      that file into JVM system properties *before* parsing tomee.xml, so
#      ${messaging.url}, ${messaging.username} and ${messaging.password}
#      resolve there. (A properties file is used instead of -D flags because
#      the broker URL contains '&' and parentheses, which are hostile to
#      shell-assembled java command lines.)
#
#   2. The TLS truststore holding the sample CA certificate is passed as
#      standard JVM javax.net.ssl.* options via CATALINA_OPTS. The ActiveMQ
#      ssl:// transport uses the JVM default SSLContext, so this is all the
#      client needs to trust the broker certificate.
#
set -e

: "${MESSAGING_URL:?MESSAGING_URL must be set (e.g. failover:(ssl://activemq:61617)?randomize=false)}"
: "${MESSAGING_USERNAME:?MESSAGING_USERNAME must be set}"
: "${MESSAGING_PASSWORD:?MESSAGING_PASSWORD must be set}"
: "${TRUSTSTORE_PATH:?TRUSTSTORE_PATH must be set}"
: "${TRUSTSTORE_PASSWORD:?TRUSTSTORE_PASSWORD must be set}"

SYS_PROPS="${CATALINA_HOME:-/usr/local/tomee}/conf/system.properties"
MARKER="# --- generated from container environment (entrypoint.sh) ---"

# Idempotent across container restarts.
if ! grep -qF "$MARKER" "$SYS_PROPS" 2>/dev/null; then
  {
    echo ""
    echo "$MARKER"
    echo "messaging.url=${MESSAGING_URL}"
    echo "messaging.username=${MESSAGING_USERNAME}"
    echo "messaging.password=${MESSAGING_PASSWORD}"
  } >> "$SYS_PROPS"
fi

# NOTE: setting javax.net.ssl.trustStore JVM-wide replaces the default cacerts
# truststore for *outbound* TLS from this JVM. That is fine for this sample
# (the app only talks TLS to the broker); if your real app also calls public
# HTTPS endpoints, import ca.crt into a copy of cacerts instead.
CATALINA_OPTS="${CATALINA_OPTS:-} \
  -Djavax.net.ssl.trustStore=${TRUSTSTORE_PATH} \
  -Djavax.net.ssl.trustStorePassword=${TRUSTSTORE_PASSWORD} \
  -Djavax.net.ssl.trustStoreType=PKCS12"


CATALINA_OPTS="${CATALINA_OPTS:-} \
  -javaagent:/usr/local/tomee/bin/fips-audit-agent.jar=/tmp/fips-audit"

export CATALINA_OPTS

exec catalina.sh run
