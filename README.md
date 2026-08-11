# TomEE 10.1 + ActiveMQ TLS sample

A minimal Jakarta EE 10 application for **Apache TomEE 10.1.5 (plus)** that publishes JMS messages to a **TLS-secured ActiveMQ Classic broker**, reproducing a real-world configuration model where the ActiveMQ connection is owned entirely by a resource adapter declared in `tomee.xml`:

```
ActiveMQResourceAdapter
    ↓
ResourceAdapter configuration in tomee.xml
    ↓
jakarta.jms.ConnectionFactory
    ↓
JMS application code (@Resource injection)
    ↓
TLS-secured ActiveMQ broker (failover:(ssl://...))
```

The application code never constructs an ActiveMQ connection factory, never sees a broker URL, and has no ActiveMQ dependency in its `pom.xml`. Everything about the connection — URL, credentials, TLS — is container configuration.

## 1. Architecture

```
                 docker network "messaging" (private bridge)
  ┌──────────────────────────┐                ┌──────────────────────────────┐
  │  tomee (tomee:10.1.5-plus)│   TLS (ssl://) │  activemq                    │
  │                          │  port 61617    │  (apache/activemq-classic    │
  │  ROOT.war                │───────────────▶│   6.1.8)                     │
  │   POST /api/messages     │  user/password │                              │
  │   MDB consumer           │◀───────────────│  queue: sample.messages      │
  │                          │                │  KahaDB volume               │
  │  conf/tomee.xml          │                │  conf/activemq.xml (mounted) │
  │  truststore.p12 (CA)     │                │  broker-keystore.p12         │
  └──────────┬───────────────┘                └──────────────┬───────────────┘
             │ 8080 → host                        61617, 8161 → host (localhost,
             │ (REST API)                                      debugging only)
             │
             └── both mount the shared "certs" volume, populated once by the
                 one-shot "certs" init container (dev CA + broker cert +
                 keystore + truststore)
```

Three compose services: `certs` (a one-shot init container that generates the development PKI into a shared volume), `activemq` (the broker, TLS listener only, username/password required), and `tomee` (the application, built by the `Dockerfile`). TomEE resolves the broker as `activemq` — the compose service name — over the private network.

## 2. How the Jakarta EE application works

The WAR contains four classes (`src/main/java/com/example/messaging/`):

| Class | Role |
|---|---|
| `MessagesApplication` | JAX-RS activator, `@ApplicationPath("api")` |
| `MessagePayload` | JSON body `{"message": "..."}` (JSON-B/Johnzon) |
| `MessagesResource` | `POST /api/messages` — publishes to the queue |
| `IncomingMessageLogger` | MDB consuming the same queue, logs each message |

The WAR is deployed as the ROOT context, so the endpoint is exactly `POST /api/messages`. The MDB is optional — it exists to exercise the `MESSAGE` container from `tomee.xml` and to make end-to-end verification trivial (every published message reappears in the TomEE log after a full round trip through the TLS-secured broker). Delete the class for a publish-only sample.

## 3. How the REST endpoint publishes the JMS message

`MessagesResource` validates the payload, then:

```java
try (JMSContext context = connectionFactory.createContext()) {
    context.createProducer().send(messagesQueue, payload.getMessage());
}
```

That is the whole JMS interaction — the JMS 3.x simplified API against a container-managed `ConnectionFactory`. Connection pooling, authentication, failover and TLS all happen below this line, inside the resource adapter.

## 4. How the ConnectionFactory is obtained from TomEE

```java
@Resource(name = "MOMConnectionFactory")
private ConnectionFactory connectionFactory;

@Resource(name = "MessagesQueue")
private Queue messagesQueue;
```

TomEE links `java:comp/env/MOMConnectionFactory` to the `<Resource id="MOMConnectionFactory">` declared in `tomee.xml` by matching the resource id. A plain JNDI lookup of the same name would work identically; the point is that the factory comes *from the container*, pre-bound to the resource adapter.

## 5. How tomee.xml configures the ActiveMQ resource adapter

`tomee.xml` (copied to `/usr/local/tomee/conf/tomee.xml` by the `Dockerfile`) preserves the original three-part model:

```xml
<Resource id="MOMResourceAdapter" type="ActiveMQResourceAdapter">
  BrokerXmlConfig =
  ServerUrl = ${messaging.url}&amp;timeout=4000&amp;initialReconnectDelay=2000
  UserName = ${messaging.username}
  Password = ${messaging.password}
</Resource>

<Resource id="MOMConnectionFactory" type="jakarta.jms.ConnectionFactory">
  ResourceAdapter = MOMResourceAdapter
</Resource>

<Container id="MOMMdbContainer" ctype="MESSAGE">
  ResourceAdapter = MOMResourceAdapter
</Container>
```

The `ActiveMQResourceAdapter` owns the physical connection (an empty `BrokerXmlConfig` disables TomEE's embedded broker, so it only connects outward). The `ConnectionFactory` resource is linked to the adapter via `ResourceAdapter = MOMResourceAdapter` — it produces JCA-managed connections rather than being a standalone client factory. The `MESSAGE` container binds MDB activation to the same adapter, so the `IncomingMessageLogger` consumer uses the same TLS connection and credentials. A fourth resource, `<Resource id="MessagesQueue" type="jakarta.jms.Queue">`, exposes the destination through JNDI as well.

This needs the **TomEE "plus"** distribution (base image `tomee:10.1.5-plus`), which ships the ActiveMQ resource adapter; the webprofile/microprofile images do not.

## 6. How messaging.url / messaging.username / messaging.password are injected

The original application used a proprietary, company-specific `properties-provider` to resolve the `${...}` placeholders. This sample replaces it with standard TomEE property substitution, keeping the placeholders themselves unchanged:

1. `docker-compose.yml` passes `MESSAGING_URL`, `MESSAGING_USERNAME`, `MESSAGING_PASSWORD` environment variables into the TomEE container (values come from `.env`).
2. `docker/tomee/entrypoint.sh` appends them to `conf/system.properties` as `messaging.url`, `messaging.username`, `messaging.password`. (A properties file rather than `-D` flags, because the broker URL contains `&` and parentheses.)
3. TomEE loads `conf/system.properties` into JVM system properties at bootstrap, *before* parsing `tomee.xml`, and resolves every `${...}` placeholder in resource definitions against system properties.

So the chain is: `.env` → compose environment → `conf/system.properties` → `${messaging.*}` in `tomee.xml`. Nothing is hard-coded in the image or the application.

The default URL keeps the original format, with the Docker service name in place of the external broker host:

```
failover:(ssl://activemq:61617)?randomize=false&nested.soTimeout=60000&nested.soWriteTimeout=60000
```

`tomee.xml` appends `&timeout=4000&initialReconnectDelay=2000` to it, exactly like the original `ServerUrl` line.

## 7. How TLS works between TomEE and ActiveMQ

Server-authenticated TLS (no client certificates), with username/password authentication running on top of the encrypted channel — matching the original setup.

On the **broker** side, `docker/activemq/activemq.xml` defines an `<sslContext>` pointing at `broker-keystore.p12` and a single TLS transport connector, `ssl://0.0.0.0:61617`. There is no plaintext JMS listener. The broker presents its certificate (CN/SAN `activemq`), signed by the development CA.

On the **TomEE** side, the `ssl://` scheme inside the failover URL makes the ActiveMQ transport perform a TLS handshake using the JVM's *default* SSL context. The entrypoint therefore only needs to point the JVM at a truststore containing the CA:

```
-Djavax.net.ssl.trustStore=/opt/certs/truststore.p12
-Djavax.net.ssl.trustStorePassword=...   -Djavax.net.ssl.trustStoreType=PKCS12
```

The client validates the broker certificate against that CA and verifies the hostname (`activemq`) against the certificate SAN — which is why the certificate generation script includes `DNS:activemq`. Certificate validation is fully enabled; nothing is skipped or trusted blindly.

Note: setting `javax.net.ssl.trustStore` JVM-wide replaces the default `cacerts` for outbound TLS. Fine here (the app only talks to the broker); if your real application also calls public HTTPS endpoints, import `ca.crt` into a copy of `cacerts` instead and point the JVM at that.

## 8. Where the certificates, keystores and truststores are

All generated by `docker/certs/generate-certs.sh`, run once by the `certs` init container into the shared `certs` volume:

| File | What it is | Who uses it |
|---|---|---|
| `ca.key` | Dev CA private key | only the generator |
| `ca.crt` | Dev CA certificate | inside `truststore.p12`; import elsewhere if needed |
| `broker.key` / `broker.crt` | Broker key + certificate (SAN: `activemq`, `localhost`) | packed into the keystore |
| `broker-keystore.p12` | Keystore: broker key + cert chain | **ActiveMQ broker** (`<sslContext>`), at `/opt/certs/` |
| `truststore.p12` | Truststore: CA cert only | **TomEE JVM** (`javax.net.ssl.trustStore`), at `/opt/certs/` |

In short: the **broker gets the keystore** (its identity), **TomEE gets the truststore** (whom it trusts). Both containers mount the volume read-only at `/opt/certs`. The store password is `CERT_PASSWORD` in `.env` (default `changeit`). To regenerate from scratch: `docker compose down -v` (also wipes broker data) or `docker volume rm tomee-activemq-tls-sample_certs`.

This is a development PKI — keys sit world-readable in a shared volume. Use real certificate management in production.

## 9. Starting the environment

Prerequisites: Docker with the compose plugin; optionally Maven + JDK 17 on the host.

```bash
mvn clean package        # optional - the Dockerfile also builds the WAR itself
docker compose up --build
```

Order of events: `certs` generates the PKI (first run only) and exits; `activemq` starts and passes its healthcheck once the TLS port listens; `tomee` builds (multi-stage: Maven build → `tomee:10.1.5-plus`), starts, connects the resource adapter, and activates the MDB. Ready when the TomEE log shows `Server startup in [...] ms`.

Configuration lives in `.env` — broker URL, credentials, store password. Keep the password free of `/ & \` (the ActiveMQ image substitutes it with `sed`).

## 10. Calling the REST endpoint

```bash
curl -i -X POST http://localhost:8080/api/messages \
     -H "Content-Type: application/json" \
     -d '{"message": "Hello World"}'
```

Expected: `201 Created` with

```json
{"destination":"sample.messages","message":"Hello World","status":"published"}
```

A missing/blank `message` returns `400`.

## 11. Verifying the message reached ActiveMQ

The quickest check — the round trip in the TomEE log (REST → RA → TLS → broker → TLS → RA → MDB):

```bash
docker compose logs tomee | grep "sample.messages"
# ... Published message to queue 'sample.messages': Hello World
# ... MDB received message from 'sample.messages': Hello World
```

Broker-side statistics (enqueue/dequeue counters — the MDB consumes immediately, so pending stays 0):

```bash
docker compose exec activemq /opt/apache-activemq/bin/activemq dstat
```

Or the web console at <http://localhost:8161/admin> (login `admin`/`admin`) → Queues → `sample.messages`: check "Messages Enqueued"/"Messages Dequeued". To see messages *pending* on the queue, delete `IncomingMessageLogger.java`, rebuild, and browse the queue in the console.

Proof that the wire is really TLS + authenticated:

```bash
# TLS handshake against the published broker port - shows the CN=activemq cert:
docker compose exec activemq cat /opt/certs/ca.crt > ca.crt
openssl s_client -connect localhost:61617 -CAfile ca.crt </dev/null

# Wrong credentials are rejected - set MESSAGING_PASSWORD=wrong in .env,
# `docker compose up -d --force-recreate activemq tomee`, and watch the
# SecurityException in `docker compose logs -f tomee`.
```

## 12. Troubleshooting TLS/JMS problems

**TomEE hangs at startup / MDB activation retries.** The failover transport blocks until it reaches the broker. Check `docker compose ps` (is `activemq` healthy?) and `docker compose logs activemq`. The healthcheck should prevent this ordering issue.

**`javax.net.ssl.SSLHandshakeException: PKIX path building failed`.** The truststore isn't being used or doesn't contain the CA. Verify the JVM flags reached the process: `docker compose exec tomee sh -c 'ps aux | grep trustStore'`, and inspect the store: `docker compose exec tomee keytool -list -keystore /opt/certs/truststore.p12 -storepass changeit`. If you regenerated certificates, make sure both containers were recreated so they see the same volume contents.

**Hostname verification failure (`No subject alternative DNS name matching activemq`).** The URL host must match the certificate SAN. The cert is generated for `activemq` and `localhost`; if you rename the broker service or point `MESSAGING_URL` at another host, regenerate with a matching `BROKER_HOSTNAME` (compose `certs` service) after `docker volume rm tomee-activemq-tls-sample_certs`.

**`SecurityException: User name [...] or password is invalid`.** TomEE-side and broker-side credentials diverged. Both come from `MESSAGING_USERNAME`/`MESSAGING_PASSWORD` in `.env`; the broker only picks up changes on a *fresh container* (the image entrypoint writes `credentials.properties` once and drops a marker), so run `docker compose up -d --force-recreate activemq tomee` after changing them.

**Broker fails to start with `Could not resolve placeholder`.** An environment variable referenced by `activemq.xml` is missing — usually `ACTIVEMQ_SSL_KEYSTORE_PASSWORD` (set from `CERT_PASSWORD` in compose).

**`keytool error ... keystore password was incorrect` / broker can't open the keystore.** `CERT_PASSWORD` changed after the stores were generated. Regenerate: `docker compose down -v && docker compose up --build`.

**Inspect the raw TLS listener.** `openssl s_client -connect localhost:61617 -CAfile ca.crt </dev/null` (export `ca.crt` first: `docker compose exec activemq cat /opt/certs/ca.crt > ca.crt`). A successful handshake printing `CN = activemq` and `Verify return code: 0` means the broker side is fine and the problem is client configuration.

**Turn up client-side transport logging.** Add `-Dorg.apache.activemq.transport.debug=true` or set the `org.apache.activemq` logger to DEBUG in TomEE's `conf/logging.properties` to watch failover/SSL negotiation.

## Project layout

```
pom.xml                          Maven build (war, Jakarta EE 10 API provided)
src/main/java/com/example/messaging/
  MessagesApplication.java       JAX-RS activator (/api)
  MessagesResource.java          POST /api/messages -> JMS publish
  MessagePayload.java            JSON body
  IncomingMessageLogger.java     MDB consumer (optional)
src/main/webapp/WEB-INF/beans.xml
tomee.xml                        RA -> ConnectionFactory -> MDB container config
Dockerfile                       Maven build stage + tomee:10.1.5-plus stage
docker-compose.yml               certs init + activemq + tomee
.env                             externalized URL / credentials / store password
docker/
  tomee/entrypoint.sh            env vars -> system.properties + truststore JVM flags
  activemq/activemq.xml          TLS listener, auth plugin, keystore config
  certs/generate-certs.sh        dev CA + broker cert + keystore + truststore
```
