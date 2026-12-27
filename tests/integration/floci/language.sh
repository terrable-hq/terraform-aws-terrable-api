#!/usr/bin/env bash
# HTTP and background workers use the same SDK images, project manifests and helper updates.
configure_language() {
  language="$1"
  source_directory="$2"
  project="$terrable_root/tests/integration/floci/http_api/$language"
  case "$language" in
    node)
      project="$terrable_root/tests/integration/floci/api_gateway/src"
      runtime_case Worker.ts nodejs24.x index.handler message.ts ../updated-message.ts
      ;;
    rust)   runtime_case src/main.rs provided.al2023 bootstrap src/message.rs ;;
    go)     runtime_case main.go provided.al2023 bootstrap message.go update/updated-message.go ;;
    python) runtime_case echo.py python3.13 echo.handler message.py ;;
    ruby)   runtime_case echo.rb ruby3.4 echo.handler message.rb ;;
    java)   runtime_case 'src/main/java/example/Echo.java >> example.Echo::handle' java21 example.Echo::handle src/main/java/example/Message.java ;;
    dotnet) runtime_case 'Echo.csproj >> Echo::Api.Echo::Handle' dotnet10 Echo::Api.Echo::Handle Message.cs ;;
  esac

  if [[ "$language" == python || "$language" == ruby ]]; then
    # Standalone scripts only need the stock Terraform image and their helper.
    terrable_fixture_args+=(--env "TF_VAR_root_include=[\"$message_path\"]")
  elif [[ "$language" != node ]]; then
    terrable_build_image="$("$terrable_engine" build --quiet \
      --build-arg TERRAFORM_IMAGE="$terrable_terraform_image" "$project")"
    record_phase "${language}_builder"
  fi
}

runtime_case() {
  terrable_fixture_args=(--env "TF_VAR_root_source=./$source_directory/$1")
  entry_source="${1%% *}"
  if [[ "$language" == dotnet ]]; then entry_source=Echo.cs; fi
  expected_runtime="$2"
  expected_handler="$3"
  message_path="$4"
  updated_message="$project/${5:-updated-message.${message_path##*.}}"
}

prepare_runtime_sources() {
  # Keep the writable project below path.root for project discovery (notably Maven).
  cp -R "$project" "$terrable_state_dir/src"
  terrable_fixture_args+=(--volume "$terrable_state_dir/src:/workspace/tests/integration/floci/$terrable_fixture/$source_directory")
}
