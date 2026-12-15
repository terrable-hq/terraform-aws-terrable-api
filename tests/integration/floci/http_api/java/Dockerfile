ARG TERRAFORM_IMAGE=docker.io/hashicorp/terraform:1.15.8
FROM ${TERRAFORM_IMAGE} AS terraform

FROM docker.io/library/maven:3.9-eclipse-temurin-21@sha256:99e61abcff91a9b1333463bd8451fb18495d6eba9250ac66a338b518f8278320
# Cache the plugins Packager 0.4 invokes, outside root's home for non-root CI.
ENV MAVEN_OPTS="-Dmaven.repo.local=/opt/maven-repo -Duser.home=/tmp"
COPY pom.xml /fixture/
RUN cd /fixture && mvn -B -ntp -Dmaven.test.skip=true package \
    org.apache.maven.plugins:maven-dependency-plugin:3.8.1:copy-dependencies
COPY --from=terraform /bin/terraform /bin/terraform
ENV MAVEN_ARGS=--offline HOME=/state
ENTRYPOINT ["/bin/terraform"]
