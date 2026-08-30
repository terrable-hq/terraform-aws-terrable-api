# Test-only Floci build. Remove the patch when an upstream release passes the
# independent read-back probes and complete Terraform/Bruno lifecycle.
FROM docker.io/maven:3.9.16-eclipse-temurin-25-noble@sha256:d67198007bb4441b07d45587320f83154de80ece3608f80408ef14c6ea847753 AS build
WORKDIR /build
RUN curl --fail --location --retry 3 \
      https://codeload.github.com/floci-io/floci/tar.gz/75c8cfc4d93b62063b6a435dff0fc77df180ff84 \
      --output /tmp/floci.tar.gz \
    && echo '6c2bcdbac284d820b431f6333c0daf197d08669e7af5f325a07a0db268251c5e  /tmp/floci.tar.gz' | sha256sum --check \
    && tar -xzf /tmp/floci.tar.gz --strip-components=1
ENV MAVEN_OPTS="-Xmx1024m"
# Cache dependencies before applying our small patch, for fast local rebuilds.
RUN mvn -B -ntp dependency:go-offline
COPY readback.patch /tmp/readback.patch
RUN git apply --check /tmp/readback.patch && git apply /tmp/readback.patch \
    && mvn -B -ntp package -Dmaven.test.skip=true

# Retain upstream's socket-permission handling and privilege drop.
FROM docker.io/floci/floci:1.7.0@sha256:bec9b9f749322444a57fb0f00d3e007ffd49015162361aab84ccecd9b4f5f8ed AS upstream
FROM docker.io/eclipse-temurin:25-jre-noble@sha256:b4c93a50fc67612798db73d68ca3b0ee4ebdd51736e59cca370e689b9797037e
WORKDIR /app
RUN useradd --system --uid 1001 --gid 0 --home-dir /app --shell /usr/sbin/nologin floci \
    && mkdir -p /app/data && chown 1001:0 /app /app/data
COPY --from=upstream /usr/local/bin/gosu /usr/local/bin/docker-entrypoint.sh /usr/local/bin/localstack-parity.sh /usr/local/bin/
COPY --from=build /build/target/quarkus-app/ /app/quarkus-app/
COPY --from=build /build/LICENSE /app/LICENSE.floci
ENV FLOCI_VERSION=1.7.0-terrable-readback \
    FLOCI_STORAGE_PERSISTENT_PATH=/app/data \
    JAVA_TOOL_OPTIONS=-Xmx512m
EXPOSE 4566
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["java", "--enable-native-access=ALL-UNNAMED", "-jar", "/app/quarkus-app/quarkus-run.jar"]
