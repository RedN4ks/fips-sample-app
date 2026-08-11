# ---------------------------------------------------------------------------
# Stage 1: build the WAR with Maven.
# (You can also run `mvn clean package` on the host first; this stage simply
# makes `docker compose up --build` work from a bare checkout.)
# ---------------------------------------------------------------------------
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /build

COPY pom.xml .
RUN mvn -q -B dependency:go-offline

COPY src ./src
RUN mvn -q -B clean package


# ---------------------------------------------------------------------------
# Stage 2: TomEE "plus", installed from the local distribution zip in
# tomee-bin/ instead of pulling the tomee:10.1.5-plus image from Docker Hub,
# on IBM Semeru 21 (JRE). Layout inspired by the community
# tomitribe/docker-tomee Dockerfiles (TomEE-10.2/jre21/Semeru/ubuntu/plus).
# ---------------------------------------------------------------------------
FROM ibm-semeru-runtimes:open-21-jre-jammy

ENV PATH=/usr/local/tomee/bin:${PATH}

ARG TOMEE_ZIP_FILE=apache-tomee-10.1.6-TT.5-plus.zip

RUN apt-get update \
    && apt-get install -y --no-install-recommends unzip \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /usr/local/tomee

WORKDIR /usr/local/tomee

# The zip carries FAT-style (Windows) permission bits, so bin/*.sh come out
# non-executable after unzip and need an explicit chmod - a tar.gz from the
# Apache mirrors wouldn't need this step.
COPY tomee-bin/${TOMEE_ZIP_FILE} /tmp/tomee.zip
RUN unzip -q /tmp/tomee.zip -d /tmp/tomee-extract \
    && mv /tmp/tomee-extract/*/* /usr/local/tomee/ \
    && rm -rf /tmp/tomee-extract /tmp/tomee.zip \
    && chmod +x bin/*.sh \
    && rm -f bin/*.bat bin/*.exe

# The resource adapter / connection factory / MDB container configuration.
COPY docker/tomee/tomee.xml /usr/local/tomee/conf/tomee.xml
COPY docker/tomee/fips-audit-agent.jar /usr/local/tomee/bin/fips-audit-agent.jar

# Entrypoint that maps MESSAGING_* environment variables to the ${messaging.*}
# placeholders in tomee.xml and wires the TLS truststore into the JVM.
COPY docker/tomee/entrypoint.sh /usr/local/bin/tomee-entrypoint.sh
RUN chmod +x /usr/local/bin/tomee-entrypoint.sh \
    && rm -rf /usr/local/tomee/webapps/ROOT

# Deploy the application as the ROOT context so the endpoint is /api/messages.
COPY --from=build /build/target/messages-app.war /usr/local/tomee/webapps/ROOT.war

# The truststore itself is provided at runtime by the shared "certs" volume
# (see docker-compose.yml); only the path is fixed here.
ENV TRUSTSTORE_PATH=/opt/certs/truststore.p12

RUN mkdir -p /tmp/fips-audit/

EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/tomee-entrypoint.sh"]
