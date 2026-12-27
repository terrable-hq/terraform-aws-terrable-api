ARG TERRAFORM_IMAGE=docker.io/hashicorp/terraform:1.15.8
FROM ${TERRAFORM_IMAGE} AS terraform

FROM docker.io/library/golang:1.26.12-bookworm@sha256:3b99e9aac875be108f84977411858dff8155b1ee26f154a4c025139f7b3353ff
# Fetch locked modules once. Packager builds the disposable source offline
# with the runner's UID and a writable build cache under /state.
COPY go.mod go.sum /fixture/
RUN cd /fixture && go mod download
COPY --from=terraform /bin/terraform /bin/terraform
ENV GOPROXY=off HOME=/state
ENTRYPOINT ["/bin/terraform"]
