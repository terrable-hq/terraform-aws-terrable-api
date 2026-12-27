ARG TERRAFORM_IMAGE=docker.io/hashicorp/terraform:1.15.8
FROM ${TERRAFORM_IMAGE} AS terraform

FROM mcr.microsoft.com/dotnet/sdk:10.0@sha256:90e7fd8e883c907d946b623372587fbca8c4f89e10823881f38409610c907fde
ENV DOTNET_CLI_TELEMETRY_OPTOUT=1 NUGET_PACKAGES=/nuget
COPY Echo.csproj /fixture/
RUN dotnet restore /fixture/Echo.csproj --runtime linux-x64 -p:UseAppHost=false
COPY --from=terraform /bin/terraform /bin/terraform
# Packager publishes to a temporary directory under the runner's UID.
ENV HOME=/state RestoreSources=/nuget
ENTRYPOINT ["/bin/terraform"]
