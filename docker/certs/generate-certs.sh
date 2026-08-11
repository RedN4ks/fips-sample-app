#!/usr/bin/env bash
#
# Development/test PKI for the TomEE <-> ActiveMQ TLS connection.
#
# Runs once inside a throwaway `eclipse-temurin` container (the `certs`
# service in docker-compose.yml) and writes into the shared `certs` volume:
#
#   ca.key               - private key of a throwaway development CA
#   ca.crt               - CA certificate.......... trusted by the TomEE side
#   broker.key/.crt      - broker key + certificate (CN/SAN = "activemq",
#                          the docker-compose service name, plus localhost)
#   broker-keystore.p12  - keystore (broker key + cert chain)... used by the
#                          ActiveMQ BROKER's sslContext to present its identity
#   truststore.p12       - truststore containing only ca.crt...... used by the
#                          TOMEE JVM (javax.net.ssl.trustStore) to validate the
#                          broker certificate
#
# Server-authenticated TLS only: the broker does not require client
# certificates (needClientAuth=false), so TomEE needs no keystore - clients
# authenticate with username/password on top of the encrypted channel,
# matching the original setup.
#
# DEV ONLY: keys are left world-readable in a shared volume so both the
# non-root broker user and TomEE can read them. Use a real PKI in production.
set -euo pipefail

CERT_DIR="${CERT_DIR:-/certs}"
PASS="${CERT_PASSWORD:-changeit}"
BROKER_HOST="${BROKER_HOSTNAME:-activemq}"
DAYS=3650

cd "$CERT_DIR"

if [ -f truststore.p12 ] && [ -f broker-keystore.p12 ]; then
  echo "Certificates already present in $CERT_DIR - nothing to do."
  exit 0
fi

echo "Generating development CA..."
openssl genrsa -out ca.key 4096
openssl req -x509 -new -key ca.key -sha256 -days "$DAYS" \
  -subj "/CN=Sample Dev CA/O=Sample" -out ca.crt

echo "Generating broker key and CSR (CN=${BROKER_HOST})..."
openssl genrsa -out broker.key 2048
openssl req -new -key broker.key -subj "/CN=${BROKER_HOST}/O=Sample" -out broker.csr

# The SAN must contain the hostname TomEE uses in the ssl:// URL - the
# docker-compose service name "activemq" - because the ActiveMQ client
# verifies the hostname by default (transport.verifyHostName=true).
cat > broker-ext.cnf <<EOF
subjectAltName = DNS:${BROKER_HOST}, DNS:localhost, IP:127.0.0.1
extendedKeyUsage = serverAuth
keyUsage = digitalSignature, keyEncipherment
EOF

echo "Signing broker certificate with the CA..."
openssl x509 -req -in broker.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -days "$DAYS" -sha256 -extfile broker-ext.cnf -out broker.crt

echo "Building broker keystore (PKCS12)..."
openssl pkcs12 -export -name broker \
  -in broker.crt -inkey broker.key -certfile ca.crt \
  -password "pass:${PASS}" -out broker-keystore.p12

echo "Building client truststore (PKCS12) with the CA certificate..."
keytool -importcert -noprompt -alias sample-dev-ca \
  -file ca.crt -keystore truststore.p12 -storetype PKCS12 -storepass "$PASS"

rm -f broker.csr broker-ext.cnf
chmod 644 ca.crt broker.crt broker-keystore.p12 truststore.p12
chmod 600 ca.key broker.key || true
# The broker container runs as the non-root 'activemq' user and only needs the
# public material + keystore, which are 644 above.

echo "Done. Contents of $CERT_DIR:"
ls -l "$CERT_DIR"
