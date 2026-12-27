ARG TERRAFORM_IMAGE=docker.io/hashicorp/terraform:1.15.8
FROM ${TERRAFORM_IMAGE} AS terraform

FROM docker.io/library/rust:1.99.1-slim-bookworm@sha256:f2c004e3d2d8b547e8cf7ffbc29205385f4e71d23e53e4e383065db5e9f822cd
RUN rustup target add x86_64-unknown-linux-musl
# Cache the locked dependencies for offline builds under the runner's UID.
# Packager builds the release binary from the disposable source at plan time.
COPY Cargo.toml Cargo.lock /fixture/
COPY src/ /fixture/src/
RUN cd /fixture && umask 000 && cargo fetch --locked --target x86_64-unknown-linux-musl
COPY --from=terraform /bin/terraform /bin/terraform
ENV CARGO_NET_OFFLINE=true HOME=/state
ENTRYPOINT ["/bin/terraform"]
