# Terrable API

**A Terraform-first way to define, package, test, and deploy serverless APIs on AWS.**

Terrable API aims to provide the compact developer experience of a serverless application manifest while keeping infrastructure declarative, inspectable, and owned by Terraform. A module instance represents one API and, as the project grows, will connect concise handler definitions to API Gateway, Lambda, IAM, logging, and deployment artifacts.

> [!IMPORTANT]
> Terrable API is experimental and not yet ready for production use. It creates callable API Gateway V2 HTTP APIs or V1 REST APIs with bundled Node.js, Rust, Go, Python, Ruby, Java and .NET Lambdas. Both versions support root, static, nested and parameterized routes with optional Cognito or Lambda authorization. REST V1 supports paths up to 16 segments.

## Why Terrable API?

Serverless APIs often make teams choose between concise application configuration and explicit infrastructure. Terrable API is intended to provide both:

- A small, handler-oriented Terraform interface.
- Normal Terraform plans, state, dependencies, and outputs.
- Reproducible Lambda packaging without a separate deployment CLI.
- Fast local integration testing against [Floci](https://floci.io/).
- Production verification against AWS where emulator parity ends.
- Focused red-green-refactor development, with documentation produced alongside each feature.

The intended interface is deliberately compact:

```hcl
module "example_api" {
  source  = "terrable-dev/terrable-api/aws"
  version = "~> 0.1"

  api_name = "example-api"
  runtime  = "nodejs22.x"

  handlers = {
    ExampleHandler = {
      source = "./ExampleHandler.ts"

      http = {
        GET = "/example-path"
      }
    }
  }
}
```

The handler routing syntax above is supported by both API versions. The Registry source/version is illustrative; the runnable examples below use a local module source.

## SQS handlers

Handlers may omit `http`. Put a named `sqs` input map inside the handler, alongside
any HTTP routes. One handler can consume multiple queues. The module still creates
its selected API Gateway API.

```hcl
handlers = {
  Worker = {
    source  = "./src/Worker.ts"
    timeout = 30
    sqs = {
      orders = {
        managed                   = true
        max_receive_count         = 5
        report_batch_item_failures = true
      }
      refunds = {
        # managed defaults to false: queue_arn is required.
        queue_arn  = aws_sqs_queue.refunds.arn
        batch_size = 5
      }
    }
  }
}
```

`managed` defaults to `false`. Existing inputs require `queue_arn`; they cannot
set queue creation or redrive options. Set `managed = true` to create a
queue without `queue_arn`; it is standard unless `fifo_queue = true`. Input names
such as `orders` are local to their handler; generated standard queue names are
`<api_name>-<handler>-<input>`.

Managed inputs accept `name`, `fifo_queue`, `content_based_deduplication`,
`deduplication_scope`, `fifo_throughput_limit`, `visibility_timeout_seconds`,
`max_receive_count` and `dead_letter_queue_arn`
alongside mapping settings. Queues use SQS-managed encryption and deployment
tags. Default visibility is six times the effective handler timeout plus the
batching window.

Setting `max_receive_count` creates a dead-letter queue (named `<queue_name>-dlq`
for standard queues) with 14-day retention, unless `dead_letter_queue_arn` selects a caller-owned
DLQ of the same type (standard or FIFO). Supplying only a DLQ ARN uses a receive
limit of 5. Omitting both settings leaves redrive unconfigured. Omit unused
`max_receive_count` and `dead_letter_queue_arn` fields rather than setting them to null.
`max_receive_count` counts SQS receives, not exact function retries. The automatic DLQ suffix limits the source queue name
to 76 characters; otherwise the limit is 80.

Existing queues remain caller-owned: configure their visibility, encryption,
redrive policy and any cross-account queue policy outside this module. Existing
standard and FIFO queues can be referenced by ARN.

For a managed FIFO queue, configure the input as follows:

```hcl
orders = {
  managed                     = true
  fifo_queue                  = true
  content_based_deduplication = true # Optional; defaults to false.
  max_receive_count           = 5
}
```

Generated FIFO names are `<api_name>-<handler>-<input>.fifo`; an explicit `name`
must include `.fifo`. Automatic FIFO DLQs use `<source_name_without_.fifo>-dlq.fifo`.
The 80-character limit (76 for a source with an automatic DLQ) includes `.fifo`.
The automatic DLQ uses the same deduplication setting as its source. Changing
`fifo_queue` replaces the queue; migrate queued messages before changing an
existing standard input.

FIFO producers must supply `MessageGroupId` and, unless content-based
deduplication is enabled, `MessageDeduplicationId`. Content-based deduplication
uses the message body, excluding attributes; enable it only when equal bodies
should be treated as duplicates. See [AWS FIFO configuration](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/APIReference/API_CreateQueue.html).
`fifo_queue` defaults to false; content-based deduplication can only be enabled
for managed FIFO inputs. Caller-owned FIFO inputs infer their type from the ARN.

Managed FIFO inputs also accept `deduplication_scope` (`queue` or `messageGroup`,
default `queue`) and `fifo_throughput_limit` (`perQueue` or `perMessageGroupId`,
default `perQueue`). To enable high throughput, add both settings to the input:

```hcl
deduplication_scope   = "messageGroup"
fifo_throughput_limit = "perMessageGroupId"
```

`perMessageGroupId` requires `deduplication_scope = "messageGroup"`. Using
`messageGroup` with `perQueue` is also valid. Omitted or null settings retain the
`queue`/`perQueue` defaults; removing explicit settings restores those defaults.
Both options apply only to managed FIFO inputs, and automatic FIFO DLQs inherit
them. Configure caller-owned queues and DLQs separately.

Group-scoped deduplication allows the same deduplication ID (or content hash)
in different message groups. Producers still supply `MessageGroupId` per message;
there is no queue-level group ID. Use multiple business groups to enable parallel
processing while retaining ordering within each group. These options do not
increase Lambda's configured concurrency limit. See [AWS FIFO throughput settings](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/APIReference/API_CreateQueue.html).

Each trigger accepts `enabled` (default true), `batch_size` (default 10),
`maximum_batching_window_in_seconds` (default 0), `maximum_concurrency` (optional,
2–1000), and `report_batch_item_failures` (default false). Standard batches above
10 require a window of at least one second; FIFO queues allow at most 10 records
and no batching window. Disabling a mapping preserves its queue and permissions.

Enable partial batch failures only when the handler returns the failed message IDs:

```typescript
export const handler = async (event) => {
  const batchItemFailures = [];
  for (const record of event.Records) {
    try {
      await processMessage(JSON.parse(record.body));
    } catch {
      batchItemFailures.push({ itemIdentifier: record.messageId });
    }
  }
  return { batchItemFailures };
};
```

Delivery is at least once, so processing must be idempotent. An uncaught exception
fails the whole batch. FIFO handlers must stop after the first failure and return
failed and unprocessed IDs to preserve ordering. Queue redrive policies govern
poison-message handling. Follow [AWS's SQS configuration guidance](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-configure.html)
for visibility and [partial batch response guidance](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-errorhandling.html)
for retry semantics.

Terrable grants each consuming handler only `sqs:ReceiveMessage`,
`sqs:DeleteMessage`, and `sqs:GetQueueAttributes` on its source queues. The inline
policy names `logs` and `sqs` are reserved (case-insensitively). Queues must be in
the Lambda Region. For customer-managed KMS encryption, add narrowly scoped
`kms:Decrypt` permission using handler policies and configure the key policy.
Cross-account queues also need a caller-managed resource policy.

The `sqs` output follows the same handler/input names. Each entry exposes `managed`,
`queue_arn`, `queue_name`, `queue_url`, `event_source_mapping_id`,
`event_source_mapping_arn`, and `dead_letter_queue` (`managed`, `arn`, `name`, `url`).
Queue URLs are available for module-managed queues; caller-owned queue URLs are
null, avoiding extra lookups and cross-account read permissions. `dead_letter_queue`
is null when this module does not configure redrive, including existing inputs.

```hcl
output "orders_queue_url" {
  value = module.api.sqs.Worker.orders.queue_url
}

# Use the queue ARN in a producer's IAM policy.
# Resource = module.api.sqs.Worker.orders.queue_arn
# Alarm queue dimension = module.api.sqs.Worker.orders.queue_name
```

Run `./scripts/test-floci.sh sqs`
for independent AWS CLI queue/DLQ/mapping/IAM checks using the public outputs,
including FIFO and deduplication attributes, delivery from managed standard/FIFO
and caller-owned queues to the Lambda log, a no-drift plan, and teardown. This
does not establish real-AWS FIFO ordering/deduplication semantics, partial
failure retries, DLQ redrive, KMS or cross-account behavior.
Floci does not populate the event-source mapping ARN; the fixture verifies its UUID
and binding instead. AWS consumers receive the provider-reported mapping ARN.
The fixture requires host Python 3 for JSON assertions.

## What works today

By default, the module creates one API Gateway V2 HTTP API. Without handlers it remains empty:

```hcl
module "example_api" {
  source = "../path/to/terrable"

  api_name = "example-api"

  tags = {
    Environment = "development"
    Team        = "platform"
  }
}
```

Add handlers to make the V2 API callable. Each handler is bundled once, deployed as a Lambda, and connected to its unauthenticated root methods through a shared Lambda proxy integration:

```hcl
module "example_api" {
  source = "../path/to/terrable"

  api_name           = "example-api"
  log_retention_days = 3
  timeout            = 30

  handlers = {
    TestHandler = {
      source  = "./src/Echo.ts"
      timeout = 60
      http = {
        GET  = "/"
        POST = "/"
        PUT  = "/"
      }
    }
  }
}
```

Both API versions accept `ANY`, `DELETE`, `GET`, `HEAD`, `OPTIONS`, `PATCH`, `POST`, and `PUT` (case-insensitive). HTTP V2 supports `/`, literal paths, named path parameters and terminal greedy parameters. REST V1 supports the same syntax with up to 16 path segments and the additional resource constraints below.

```hcl
handlers = {
  ListThreads = {
    source = "./src/ListThreads.ts"
    http   = { GET = "/threads" }
  }
  Thread = {
    source = "./src/Thread.ts"
    http   = { GET = "/threads/{id}", DELETE = "/threads/{id}" }
  }
  Message = {
    source = "./src/Message.ts"
    http   = { GET = "/threads/{id}/messages/{message_id}" }
  }
  Files = {
    source = "./src/Files.ts"
    http   = { ANY = "/files/{proxy+}" }
  }
}
```

A request to `/threads/abc/messages/42` gives the handler
`event.pathParameters = { id: "abc", message_id: "42" }`. Query strings are separate
from the route path and appear in `event.queryStringParameters`. The existing
expanded form, such as `GET = { path = "/threads/{id}", authorizer = "Customers" }`,
also works. Each handler's `http` object maps method names to paths; use separate
handler entries for multiple paths with the same method. They may reference the
same source file, but each entry creates its own Lambda.

Paths are case-sensitive and are preserved exactly. Literal segments use URL
unreserved characters: letters, digits, `-`, `.`, `_`, and `~`. Parameter names use
letters, digits and underscores, occupy a whole segment, and must be unique within
a path. `{proxy+}` captures one or more remaining segments and must be last.
Terrable rejects trailing or repeated slashes, `.`/`..` segments, malformed braces,
whitespace, query/fragment suffixes, percent-encoded templates and literal wildcards.
Encoded values belong in incoming requests, not route declarations. It also rejects
duplicate method/path pairs (after uppercasing the method) and equivalent matching
shapes such as `GET /threads/{id}` plus `GET /threads/{name}`.

API Gateway selects the most specific matching route: literal routes such as
`/threads/latest` take precedence over parameters, and explicit methods take
precedence over `ANY` for the same path. Greedy routes match remaining child
segments. See [AWS HTTP route selection](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-develop-routes.html).

Lambda invoke permissions retain the selected API, stage, method and literal path
segments; `ANY` wildcards the method and path parameters become `*`. IAM wildcards
can span `/`, so these permissions are not a substitute for route authorization.
Existing root route addresses and permission statement IDs remain unchanged.

REST V1 creates and shares an API Gateway resource for every path prefix. All
methods and descendants under a parent must use the same parameter name: for
example, `/threads/{id}` and `/threads/{id}/messages` can coexist, while
`/threads/{thread_id}/messages` conflicts with the first route. A named and a
greedy parameter cannot be siblings under the same REST parent. REST literal
segments also exclude `~`, which HTTP V2 permits.

The REST tree supports up to 16 segments; longer declarations fail during planning.
Terraform requires explicit dependency levels for parent/child resources, so the
module bounds that tree while retaining individually managed resources. HTTP V2
has no module-imposed depth bound. Renaming a REST parameter updates that
resource in place; resource, method, integration and CORS keys omit the parameter
name to preserve their identities and avoid conflicting duplicate children or
methods. The API, root methods and root CORS resources retain their existing
identities. REST route edits, including parameter renames, trigger a fresh stage
deployment.

V2 routes are published automatically to the `$default` stage, so `api_endpoint` is callable without a stage suffix. V2 uses [Lambda payload format `2.0`](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-develop-integrations-lambda.html): handlers read the method from `event.requestContext.http.method` and the body from `event.body`.

Set `api_gateway_v1 = {}` in the same module block to use a Regional V1 REST API instead. V1 routes are published to the named `default` stage and `api_endpoint` includes `/default`. Packaging, runtime settings, IAM and logs are shared between both versions.

### Scheduled functions

Declare functions in `handlers` and schedules separately. Omit `http` for a
schedule-only function; the module still creates its selected API, with no routes.
A function may have both HTTP routes and any number of schedules. Removing a
schedule preserves its declared handler and any other triggers.

```hcl
handlers = {
  Refresh = { source = "./src/Refresh.ts" }
}
schedules = {
  frequent = {
    handler    = "Refresh"
    expression = "rate(5 minutes)"
    input      = jsonencode({ job = "refresh" })
  }
  daily = {
    handler    = "Refresh"
    expression = "cron(0 12 * * ? *)"
    enabled    = false
  }
}
```

Each entry creates an EventBridge scheduled rule on the default event bus, one
Lambda target, and permission restricted to that rule's ARN. This uses
[EventBridge scheduled rules](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-scheduled-rule-pattern.html),
not the separate EventBridge Scheduler service. Cron expressions have six fields
and use UTC; rates support positive whole minutes, hours or days with matching
singular/plural units. AWS validates full cron semantics. Delivery has minute-level
precision and can be retried, so handlers should tolerate duplicate events.

`enabled` defaults to `true`. `input` is an optional JSON string: use `jsonencode`
for a custom event; when omitted, the handler receives the standard EventBridge
scheduled event. Schedule keys accept 1–64 letters, digits, underscores, dots or
hyphens. `schedule_rule_names` maps these keys to deployment-specific AWS rule
names. Rules receive the deployment's tags. Time zones, one-time schedules,
custom retry policies and dead-letter queues are not exposed by this input.

### Authorization inheritance

```hcl
authorizers = {
  Customers = {
    cognito = {
      user_pool_arn = var.customer_pool_arn
      client_ids   = [var.web_client_id] # V2 only; omit for V1.
    }
  }
  Staff = {
    lambda = {
      source                  = "./src/StaffAuthorizer.ts"
      cache_ttl_seconds       = 0
      payload_format_version  = "2.0" # V2 only.
      enable_simple_responses = true  # V2 only.
    }
  }
}

handlers = {
  Account = {
    source     = "./src/Account.ts"
    authorizer = "Customers"
    scopes     = ["account/read"]
    http = {
      GET    = "/"
      POST   = { path = "/", scopes = ["account/write"] }
      DELETE = { path = "/", authorizer = "Staff" }
      HEAD   = { path = "/", authorizer = null }
    }
  }
}
```


Handlers can set `authorizer` and `scopes` defaults. HTTP methods accept the existing
`GET = "/"` shorthand or an object containing `path`, optional `authorizer`, and
optional `scopes`. These forms can be mixed within and across handlers.

Omitted method settings inherit. An explicit `authorizer = null` makes a method
public and clears inherited scopes. Explicit scopes replace the entire list;
`[]` or `null` clears it. Selecting a different authorizer starts with no scopes
unless the method supplies them; repeating the same authorizer retains defaults.
When forwarding routes through your own Terraform variables, preserve omitted
attributes: an upstream `optional(string)` can insert `authorizer = null`, which
this interface deliberately interprets as public.

Non-empty scopes require Cognito authorization. API Gateway accepts a token
matching at least one configured scope; the list is not an all-scopes requirement.
Unknown references, misspelled
fields, and duplicate method/path declarations are rejected.

Named `authorizers` contain exactly one `cognito` or `lambda` definition. A Cognito
definition accepts `user_pool_arn`, optional `identity_source` (Authorization header
by default), and **V2-only required** `client_ids`. V2 uses the pool issuer and
client IDs as JWT audiences. V1 uses native Cognito user-pool authorization and
rejects `client_ids`; it does not provide equivalent audience enforcement. Pools
and app clients remain caller-owned. Scopes are set on handlers or HTTP methods.

Lambda authorizers define `source` directly under `authorizers.<name>.lambda`,
with optional `timeout`, `environment_variables`, `policies`, and `inline_policies`.
They inherit module-wide function defaults and policy/environment merge rules,
receive their own role and logs, and have no HTTP integration. Names use
`<api_name>-authorizer-<name>` and cannot collide with handler names.

`type` defaults to `REQUEST`; V1 also accepts `TOKEN`. `identity_sources` is a
list of API-native expressions, defaulting to the Authorization header.
`cache_ttl_seconds` defaults to `0` (disabled), and accepts integers up to 3600.
V2 `payload_format_version` defaults to `2.0`; simple responses default to enabled
for `2.0` and disabled for `1.0`. Set `enable_simple_responses = false` for policy
responses with `2.0`. V1 rejects both V2-only settings and always requires policies.
V1 TOKEN also accepts `identity_validation_expression`.

Caching is shared according to the explicit identity sources. For V2 decisions
that vary by route, include `$context.routeKey` alongside the identity header;
for V1 REQUEST include suitable method/path context in the identity sources, such as `context.httpMethod` and `context.resourcePath`.
`$context.routeKey` and `context.resourcePath` distinguish route templates; neither
separates individual IDs within `/threads/{id}`. Keep caching disabled for item-specific authorization unless
your identity sources and returned policies safely distinguish those requests. See
[AWS authorizer caching](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-lambda-authorizer.html#http-api-lambda-authorizer.caching).
TOKEN policies with caching must cover all methods that reuse the token.
The AWS provider models V2 identity sources as a set; their declaration order is
not a stable V2 API contract. V1 preserves the supplied order in its expression.

A V2 simple-response authorizer exports `handler` and returns
`{ isAuthorized: boolean, context?: object }`. V1 and V2 policy-response modes
return `principalId`, an IAM `policyDocument`, and optional `context`. Authorizer
payload format is independent of the HTTP handler's integration payload format.
With V1 REQUEST caching disabled, missing identity values reach your function;
return a deny policy to reject them. V2 validates configured identity sources
before invocation. See [AWS Lambda authorizers](https://docs.aws.amazon.com/apigateway/latest/developerguide/apigateway-use-lambda-authorizer.html)
and [HTTP API authorizers](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-lambda-authorizer.html).

### Cross-origin requests

Set `cors` to give the selected API an explicit cross-origin resource sharing policy:

```hcl
module "api" {
  source = "../path/to/terrable"

  api_name = "example"
  cors = {
    allow_origins     = ["https://app.example"]
    allow_methods     = ["GET", "POST", "OPTIONS"]
    allow_headers     = ["authorization", "content-type"]
    expose_headers    = ["x-request-id"]
    allow_credentials = true
    max_age           = 7200
  }

  handlers = {
    TestHandler = {
      source = "./src/Echo.ts"
      http   = { GET = "/" }
    }
  }
}
```

V2 HTTP APIs pass the complete policy to API Gateway's native CORS configuration. API Gateway answers preflight requests and adds the configured headers to integration responses. Multiple exact origins and API Gateway's `http://*` and `https://*` prefix patterns are supported.

V1 REST APIs instead receive an unauthenticated `OPTIONS` method with a mock `200` integration at the root and every declared non-root route path. A REST preflight response can return only one valid static `Access-Control-Allow-Origin`, so V1 rejects multiple origins. Because Terrable's ordinary V1 methods use Lambda proxy integrations, each handler must also return the appropriate CORS headers on its actual responses; API Gateway has no integration response in which Terrable can inject them. For example:

```typescript
return {
  statusCode: 200,
  headers: {
    "access-control-allow-origin": "https://app.example",
    "access-control-allow-credentials": "true",
  },
  body: "ok",
};
```

`allow_origins` is required. The remaining fields default to the common API methods, AWS request headers, no exposed headers, credentials disabled, and a 3600-second preflight cache. Credentials cannot be combined with the `*` origin, and `max_age` must be between 0 and 86400 seconds. A V1 handler cannot define its own `OPTIONS` route when `cors` is set because Terrable owns that managed preflight method. Omitting `cors` creates no CORS resources and preserves the previous API and deployment behavior.

V1 REST APIs support `REGIONAL`, `EDGE`, and `PRIVATE` endpoints. `REGIONAL` remains the default; select an edge-optimized public endpoint explicitly:

```hcl
module "api" {
  source = "../path/to/terrable"

  api_name = "example"
  api_gateway_v1 = {
    endpoint_type = "EDGE"
  }
}
```

A private REST API must associate at least one existing execute-api interface VPC endpoint and carry a valid API Gateway resource policy. Terrable accepts both as caller-owned inputs and forces the AWS-required dual-stack address type; it does not create network resources or invent access policy:

```hcl
module "api" {
  source = "../path/to/terrable"

  api_name = "internal-example"
  api_gateway_v1 = {
    endpoint_type    = "PRIVATE"
    vpc_endpoint_ids = [aws_vpc_endpoint.execute_api.id]
    resource_policy  = data.aws_iam_policy_document.private_api.json
  }
}
```

Public V1 APIs must not set `vpc_endpoint_ids`. V2 HTTP APIs are always Regional in AWS and therefore have no endpoint-type setting. Endpoint-type updates are visible Terraform changes; AWS supports edge-optimized to Regional or private, Regional to edge-optimized or private, and private to Regional, but not private directly to edge-optimized. Review endpoint migrations before applying them.

For example, a V2 `src/Echo.ts` can export:

```typescript
type Event = {
  requestContext: { http: { method: string } };
  body: string | null;
};

export async function handler(event: Event) {
  return {
    statusCode: 200,
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      method: event.requestContext.http.method,
      body: event.body,
    }),
  };
}
```

V1 handlers receive the method as `event.httpMethod` instead.

### ACM certificates

Terrable can manage one DNS-validated ACM certificate for a custom API domain. Supply the exact domain name and the ID of its caller-owned public Route53 hosted zone; Terrable requests the certificate, creates its validation CNAME, waits for ACM to issue it, and exposes the validated ARN:

```hcl
module "api" {
  source = "../path/to/terrable"

  api_name = "example-api"
  acm_certificate = {
    managed = {
      domain_name    = "api.example.com"
      hosted_zone_id = "Z0123456789ABC"
    }
  }
}
```

Terrable deliberately requires `hosted_zone_id`; it does not infer a parent zone from the domain name. The managed certificate receives the deployment tags and uses the module's AWS provider Region. Regional API Gateway domains require a certificate in the API Region. Edge-optimized REST domains require a certificate in `us-east-1`, so use an existing ARN from a separately configured provider when the API itself is deployed elsewhere.

To retain ownership of the certificate outside this module, pass its ARN instead:

```hcl
module "api" {
  source = "../path/to/terrable"

  api_name = "example-api"
  acm_certificate = {
    existing_arn = aws_acm_certificate.api.arn
  }
}
```

Managed and existing modes are mutually exclusive. `acm_certificate_arn` returns the issued managed ARN or the existing ARN; `acm_certificate_domain_name` returns the configured managed name and is `null` for existing certificates. Use `custom_domain` to attach the certificate to an API Gateway domain. Route53 API aliases remain caller-owned.

### Custom API domains

Set `custom_domain.managed.domain_name` to create a public API Gateway custom domain using the managed or existing `acm_certificate` configuration:

```hcl
module "api" {
  source = "terrable-hq/terrable-api/aws"
  api_name = "example"
  handlers = {
    Hello = { source = "./src/Hello.ts", http = { GET = "/" } }
  }
  acm_certificate = {
    managed = { domain_name = "api.example.com", hosted_zone_id = "Z0123456789ABC" }
  }
  custom_domain = {
    managed   = { domain_name = "api.example.com" }
    base_path = "service" # Omit to map the domain root.
  }
}

resource "aws_route53_record" "api" {
  zone_id = "Z0123456789ABC"
  name    = module.api.custom_domain.domain_name
  type    = "A"
  alias {
    name                   = module.api.custom_domain.target_domain_name
    zone_id                = module.api.custom_domain.hosted_zone_id
    evaluate_target_health = false
  }
}
```

The mapping selects the REST `default` stage or HTTP `$default` stage automatically. This example serves the root handler at `https://api.example.com/service`. At least one HTTP route is required. `base_path` supports one non-empty segment of up to 300 characters; omit it for a root mapping. Nested mapping paths are not supported in this version.

To keep domain ownership outside Terrable, set `custom_domain = { existing_name = "api.example.com", base_path = "service" }`. Terrable reads the domain's DNS target and creates only its mapping. The domain must already exist in the API's account and Region; no certificate input is required for an existing domain. Each domain/path pair must be available: Terrable does not adopt or overwrite another mapping. A domain created by another module can be referenced through its `custom_domain.domain_name` output, which waits for its mapping to be ready.

Managed HTTP domains are Regional. Managed REST domains follow `api_gateway_v1.endpoint_type` (`REGIONAL` or `EDGE`). All managed domains use TLS 1.2. Regional certificates must be in the API provider Region; Edge certificates must be in `us-east-1`. To manage an Edge domain in another API Region, supply an existing certificate ARN from `us-east-1`. AWS validates certificate issuance and hostname coverage. Existing HTTP domains must be Regional with TLS 1.2. Private REST domains are not supported.

`custom_domain` returns `domain_name`, `target_domain_name`, `hosted_zone_id`, and the mapped HTTPS `url`. Use the target and zone ID for a Route53 alias, or the target for a CNAME with another DNS provider. Terrable does not create the API DNS record. Omitting `custom_domain` preserves the ordinary execute-api endpoint and creates no domain or mapping resources.

### Lambda packaging

[Terrable Packager](https://registry.terraform.io/providers/terrable-hq/packager/latest) builds each Lambda when Terraform reads its source, usually at plan time. You can mix languages in one API. All functions default to 128 MB of memory and a 3-second timeout.

```hcl
module "api" {
  source   = "../path/to/terrable"
  api_name = "my_api"

  handlers = {
    Reports = {
      source  = "./reports/orders.py >> orders.list_orders"
      runtime = "python3.14"
      include = ["lib/totals.py", "templates/report.json"]
      http    = { GET = "/reports" }
    }
    MailboxMessages = {
      source = "./api/src/bin/mailbox-messages.rs"
      http   = { GET = "/v1/mailbox/messages" }
    }
    Health = {
      source = "./api/health.ts"
      http   = { GET = "/health" }
    }
  }
}
```

**Upgrading to Packager 0.4.x** requires removing any development override, updating older root provider constraints to `~> 0.4.0` and running `terraform init -upgrade`. Review the lockfile and plan before applying. Existing `source` paths still work. Replace `nodejs20.x` with a supported runtime. Packager now checks the source against the target runtime at plan time.

#### Runtime selection

For both `handlers.<name>` and `authorizers.<name>.lambda`, an optional `runtime` overrides the default for just that function. Packager uses the selected runtime to build the ZIP, validates the source extension and supplies the final Lambda handler name. The module-level `runtime` still selects the default for JavaScript and TypeScript only.

| Source | Default runtime | Requirements on the Terraform runner |
| --- | --- | --- |
| JavaScript or TypeScript | `nodejs24.x` | Embedded esbuild, plus a package manager for dependencies |
| Rust `.rs` | `provided.al2023` | Cargo and the Linux x86-64 musl target |
| Go `.go` | `provided.al2023` | Go module with a main package and CGO disabled |
| Python `.py` | `python3.13` | uv for dependencies, which must have Linux x86-64 wheels |
| Ruby `.rb` | `ruby3.4` | Matching Ruby and Bundler for pure gems |
| Java `.java` | `java21` | Matching JDK plus Maven or Gradle, project under the root Terraform directory |
| C# `.cs` or project `.csproj` | `dotnet10` | .NET 10 SDK |

Use `include` for Python and Ruby helpers or assets. Give a list or set of individual file paths relative to the handler directory. Their relative paths are preserved in the ZIP. Packager rejects directories, paths outside that directory, and nonempty includes for other languages. Standalone Python and Ruby handlers with local includes need no host interpreter. Review and commit generated dependency locks before using read-only builds.

To select a specific export or method, append `>>` and the full Lambda handler name to `source`, for example `"./orders.ts >> index.create"` or `"./src/main/java/shop/Orders.java >> shop.Orders::create"`. Packager cannot check that the method exists. Rust and Go register their own handlers and standalone C# files use the published assembly name. These three forms do not support overrides. See [Packager's bundle reference](https://registry.terraform.io/providers/terrable-hq/packager/0.4.0/docs/data-sources/bundle) for supported targets and project layouts.

Only plan trusted sources. Package managers, build tools and plugins can execute code during planning. Preserve the complete artifact path when passing plans between runners.

**Rust** uses a Cargo binary target. Point `source` at its entry file. Its `main` must run a Lambda Runtime API client, for example through `lambda_http` for an HTTP handler. Packager puts the Linux x86_64 executable at the ZIP root as `bootstrap`. Terrable selects `provided.al2023` and `bootstrap` for each `.rs` source automatically.

Install Cargo and the Linux target (`rustup target add x86_64-unknown-linux-musl`) wherever Terraform runs, including inside any Terraform container. Provide a writable `build_directory` for the ZIP and Cargo build cache. Commit an up-to-date `Cargo.lock` for repeatable builds and read-only sources. Only plan trusted Rust projects, as Cargo can execute build scripts and procedural macros.

**JavaScript and TypeScript** use embedded esbuild to produce a CommonJS `index.js`. Export `handler` by default or use a named export. The default runtime is `nodejs24.x`, with `nodejs22.x` and `nodejs26.x` also supported.

Standalone files need no Node.js installation. In a project with dependencies, provide npm, pnpm or Yarn on the Terraform runner and allow access to the package registry. Packager restores dependencies in isolation with lifecycle scripts disabled. Planning can create a missing lockfile. Commit it for repeatable builds and update stale locks using your package manager. TypeScript is transpiled without type checking. Native addons and extra assets are unsupported for Node.js.

#### Shared Lambda settings

- Set the module-wide `timeout` to change the fallback for every Lambda, or set `handlers.<name>.timeout` for one handler. A handler value takes precedence over the module-wide value. Both accept whole seconds from `1` through AWS Lambda's maximum of `900`; omitting both preserves the 3-second default.
- Relative handler sources and `build_directory` resolve from the root Terraform configuration. When composing another local module, pass `${path.module}/src/Echo.ts` to locate sources beside that module.
- Artifacts default to `.terrable/build/<sha256>/<name>.zip` (gitignored). Keep each ZIP until all saved plans that reference it expire. Set `build_directory` to a writable absolute or root-relative directory when sources are read-only. Preserve artifacts at the same path between a saved plan and its apply.
- Changes to imported source files are rebundled and uploaded through Lambda's `source_code_hash`.
- Each Lambda has its own execution role, Terraform-managed `/aws/lambda/<function-name>` log group, and permission to create execution-environment-specific streams and write events only within that group. Set the module-wide `log_retention_days` input to change every handler log group's retention from the 14-day default; application IAM can be added as described below. Memory configuration is not exposed yet.
- Function and role names are `${api_name}-${handler_name}`; keep the combined name within 64 characters using letters, digits, `_` and `-`.

### Environment variables

Set `global_environment_variables` for values shared by every handler and `environment_variables` inside one handler for local values. Terrable merges the maps independently for each Lambda; a handler value wins when the same key exists globally:

```hcl
module "api" {
  source = "../path/to/terrable"

  api_name = "example-api"

  global_environment_variables = {
    LOG_LEVEL     = "info"
    SHARED_SECRET = var.shared_secret
  }

  handlers = {
    TestHandler = {
      source = "./src/Echo.ts"
      http   = { GET = "/" }

      environment_variables = {
        LOG_LEVEL      = "debug"
        HANDLER_SECRET = var.handler_secret
      }
    }
  }
}
```

In this example, `TestHandler` receives `LOG_LEVEL = "debug"` plus both secret values. Other handlers receive the global `LOG_LEVEL = "info"` and `SHARED_SECRET`, but never `HANDLER_SECRET`. A handler with neither global nor local values has no Lambda environment block.

Terrable marks the global input and every merged Lambda environment map as sensitive so Terraform redacts them from normal CLI output. No environment values are exposed as module outputs. Sensitive values are still stored in Terraform state, so use an encrypted, access-controlled remote backend and avoid committing local state.

### IAM policies

Terrable keeps ownership of each handler's execution role and trust policy. Add managed policy ARNs or inline JSON documents globally for every handler, locally for one handler, or in both scopes:

```hcl
data "aws_iam_policy_document" "read_shared_parameter" {
  statement {
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.shared.arn]
  }
}

module "api" {
  source = "../path/to/terrable"

  api_name = "example-api"

  global_policies = {
    SharedManagedPolicy = aws_iam_policy.shared.arn
  }
  global_inline_policies = {
    ReadSharedParameter = data.aws_iam_policy_document.read_shared_parameter.json
  }

  handlers = {
    ReadHandler = {
      source = "./src/Read.ts"
      http   = { GET = "/" }

      policies = {
        HandlerManagedPolicy = aws_iam_policy.handler.arn
      }
      inline_policies = {
        ReadHandlerParameter = data.aws_iam_policy_document.read_handler_parameter.json
      }
    }
  }
}
```

`global_policies` and each handler's `policies` are maps of managed policy ARNs. Terrable deduplicates an ARN supplied through both scopes for the same role and treats these maps as the complete managed-policy attachment set for its module-owned role; out-of-band managed policy attachments are removed on the next apply. Map keys must not collide between the global and local scope of one handler.

`global_inline_policies` and each handler's `inline_policies` are maps of IAM policy JSON strings. The map key becomes the inline policy name, so `data.aws_iam_policy_document.example.json` can be passed directly. Names must meet IAM's 1-128 character requirements, must be unique without relying on letter case, must not collide between scopes, and cannot be `logs` or `sqs`, which Terrable reserves for its logging and queue-consumption permissions. Invalid JSON is rejected during input validation.

Omitting all four maps preserves the existing least-privilege role with only its per-handler logging permission. Supplying a custom execution role is not supported.

### Deployment grouping

Each module instance creates one regional [AWS Resource Group](https://docs.aws.amazon.com/ARG/latest/userguide/resource-groups.html) for its deployment. Terrable applies `terrable:deployment = api_name` and any caller-supplied `tags` to every resource type that the AWS provider allows to be tagged. The Resource Group queries that tag across all resource types supported by AWS Resource Groups, giving the deployment one saved AWS view of its supported members.

The group is named `terrable-<normalised-api-name>`: the API name is lowercased, unsupported characters become `-`, and the result is limited to AWS's 128-character group-name limit. Use an `api_name` that remains unique after normalisation within an AWS account and Region. `terrable:deployment` is reserved; set ordinary organizational tags through `tags` instead. The Resource Group itself receives those caller tags but is the container rather than a member of its own query.

[AWS Resource Group membership support](https://docs.aws.amazon.com/ARG/latest/userguide/supported-resources.html) is narrower than AWS tagging support. API Gateway V1/V2 APIs, V1 stages, Lambda functions, and CloudWatch log groups currently appear as tag-query members. IAM roles and API Gateway V2 stages receive the shared tags but are not currently supported as members. API Gateway methods, routes, integrations and deployments, Lambda permissions, and inline IAM role policies cannot be tagged through the AWS provider, so remain associated through their tagged parent and Terraform state. The Resource Group is a discovery and operations view; Terraform state remains the lifecycle authority for every resource.

Set `deployment_grouping_enabled = false` only for AWS-compatible environments that cannot implement Resource Groups or persist Terrable's required tag, such as the pinned Floci test emulator. Terrable then omits `terrable:deployment` and the Resource Group, while ordinary caller `tags` remain active; `resource_group_name` and `resource_group_arn` are `null`.

Inputs:

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `api_name` | `string` | Yes | Name of the selected API Gateway API. |
| `custom_domain` | `object({ managed?, existing_name?, base_path? })` | No | Manage a public custom domain using `managed.domain_name`, or map `existing_name`; optional single-segment base path. |
| `acm_certificate` | `object({ existing_arn?, managed? })` | No | Choose an existing ACM certificate ARN or manage one DNS-validated certificate with `managed.domain_name` and `managed.hosted_zone_id`. The modes are mutually exclusive. |
| `api_gateway_v1` | `object({ endpoint_type?, vpc_endpoint_ids?, resource_policy? })` | No | Selects a V1 REST API. Defaults to `REGIONAL`; also supports `EDGE` and `PRIVATE`. Private APIs require endpoint IDs and a JSON resource policy. |
| `cors` | `object({ allow_origins, allow_methods?, allow_headers?, expose_headers?, allow_credentials?, max_age? })` | No | Cross-origin policy. V2 uses native API CORS; V1 creates preflight responses at the root and each declared path, and requires proxy handlers to return actual-response headers. |
| `authorizers` | object | No | Named Cognito or Lambda definitions, referenced by handler defaults and inline method overrides. |
| `handlers` | object | No | Handler sources, optional `runtime` and `include`, optional named `sqs` inputs and optional mixed shorthand/object HTTP routes, authorization defaults, optional per-handler timeout overrides, and optional handler-specific environment variables. Bundled and deployed for V1 or V2. |
| `schedules` | `map(object({ handler, expression, enabled?, input? }))` | No | Independent EventBridge rate/cron rules referencing handlers; enabled by default, with optional JSON input. |
| `runtime` | `string` | No | Default JavaScript and TypeScript runtime, initially `nodejs24.x`. See [runtime selection](#runtime-selection). |
| `timeout` | `number` | No | Lambda timeout in whole seconds used when a handler has no override; accepts `1`-`900` and defaults to `3`. |
| `global_environment_variables` | `map(string)` | No | Sensitive environment variables applied to every handler; handler-specific values override matching keys. |
| `global_policies` | `map(string)` | No | Managed IAM policy ARNs attached to every handler role. |
| `global_inline_policies` | `map(string)` | No | JSON IAM policy documents added to every handler role. |
| `build_directory` | `string` | No | Artifact directory; defaults to `.terrable/build`. |
| `log_retention_days` | `number` | No | CloudWatch Logs retention for every handler log group; defaults to `14`. |
| `tags` | `map(string)` | No | Tags added to every taggable deployment resource. `terrable:deployment` is reserved and added automatically. |
| `deployment_grouping_enabled` | `bool` | No | Add Terrable's deployment tag and create the AWS Resource Group; defaults to `true`. Disable only for unsupported emulators. |

Outputs:

| Name | Description |
| --- | --- |
| `api_id` | API Gateway API ID. |
| `api_endpoint` | V1 `default` stage URL, or the V2 API endpoint. `null` for V1 without routes; V2 retains its endpoint but is not callable without routes. |
| `execution_arn` | API Gateway execution ARN. |
| `schedule_rule_names` | EventBridge rule names keyed by schedule key. |
| `sqs` | Queue, optional DLQ, and mapping identifiers keyed by handler and SQS input name. |
| `handlers` | Function name/ARN/invoke ARN, role name/ARN, and log group name/ARN keyed by handler name. |
| `authorizers` | API authorizer ID and optional Lambda function/role/log identifiers keyed by authorizer name. |
| `custom_domain` | Domain name, DNS target and hosted zone ID, and mapped HTTPS URL; `null` when omitted. |
| `acm_certificate_arn` | Validated managed ACM certificate ARN or caller-supplied existing ARN; `null` when omitted. |
| `acm_certificate_domain_name` | Managed certificate domain name; `null` for existing certificates and when omitted. |
| `resource_group_name` | Name of the deployment's AWS Resource Group. |
| `resource_group_arn` | ARN of the deployment's AWS Resource Group. |

Resource outputs expose stable identifiers for composition, rather than complete
provider resource objects (which can include sensitive settings and implementation
details). For example:

```hcl
resource "aws_cloudwatch_metric_alarm" "worker_errors" {
  alarm_name          = "worker-errors"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 60
  statistic           = "Sum"
  threshold           = 0
  dimensions = {
    FunctionName = module.api.handlers.Worker.function_name
  }
}
```

Each `handlers` entry contains `function_name`, `function_arn`, `invoke_arn`,
`role_name`, `role_arn`, `log_group_name`, and `log_group_arn`.
`authorizers.<name>.id` identifies either API version's authorizer;
`authorizers.<name>.function` has the same seven Lambda fields or is null for Cognito.
Omitted features return empty maps. Managed policies/attachments, API integrations,
permissions and deployment bookkeeping remain module-owned; use the published
identifiers to add alarms, producer permissions or other caller-owned resources.
Manage execution-role policies through the module's policy inputs so its attachment
reconciler retains a single owner of that configuration.

Selecting V1 replaces the V2 API rather than upgrading it in place; review the plan before switching an existing deployment. Existing empty V2 APIs keep their identity and outputs. V2 handler declarations that were previously ignored now create Lambda resources and routes; review that plan when upgrading.

## Local development

### Requirements

- GNU Make.
- Python 3 for the SQS integration fixture.
- Docker or Podman with a running container engine.

Terraform, Floci, the AWS CLI and Bruno run in pinned upstream container images; provider versions are recorded in the dependency lock files. No host Terraform, AWS CLI, Bruno or Lambda language SDKs are needed. The compiled-language scenarios build local images from pinned toolchains. Allow network access for images and build dependencies. On ARM, Docker must be able to execute Linux x86-64 binaries for the Rust and Go Lambdas.

The Floci test mounts the engine's Docker-compatible socket so it can launch real Lambda runtime containers. This gives Floci control of that engine: use a trusted local development engine, not a production daemon. Podman's socket is detected automatically; use `TERRABLE_DOCKER_SOCKET=/path/to/socket` for a nonstandard Docker socket. No host ports or real AWS credentials are used.

### Run the tests

```shell
# Fast Terraform contract tests with mocked providers
make test

# Deploy API, CORS, timeout, IAM and authorizer scenarios through Floci and Bruno, then tear them down
make test-floci

# Verify signed provider checksums for Linux AMD64 and ARM64 containers
make test-locks

# Run every credential-free local check
make test-all
```

### Verify a Lambda handler

Run one scenario with `./scripts/test-floci.sh <scenario>`. For example, this command builds and deploys the C# project, invokes it, changes a second C# source file and verifies the new responses. It works without a local .NET installation.

```shell
./scripts/test-floci.sh dotnet-http-api
```

| Scenario | Root Lambda | Build environment |
| --- | --- | --- |
| `http-api` | Node.js 22, TypeScript named export | Built-in esbuild |
| `rust-http-api` | Rust Cargo binary | Rust with the Linux musl target |
| `go-http-api` | Go main package | Go with locked modules |
| `python-http-api` | Python 3.13 with an included module | Stock Terraform image |
| `ruby-http-api` | Ruby 3.4 with an included helper | Stock Terraform image |
| `java-http-api` | Java 21 named method | Maven and JDK 21 |
| `dotnet-http-api` | .NET 10 named method | .NET 10 SDK |

Each scenario deploys a V2 API with the selected handler alongside Node routes. The AWS CLI checks the live runtime, handler, retention, routes and permissions. The same Bruno collection checks GET, POST and PUT, including JSON, empty and Unicode bodies, before and after a helper changes. A final plan checks for drift before destroy. Find JUnit reports and phase timings in `.terrable/test-results/floci/<scenario>/`.

Other scenarios are `rest-api-regional`, `rest-api-edge`, `rest-api-cors`, `rest-api-paths`, `handler-timeouts`, `schedules`, `sqs`, `iam-policies`, `authorizers-v1` and `authorizers-v2`. Set `TERRABLE_CONTAINER_ENGINE=docker` or `podman` when both are installed.

### Continuous integration

The `Test` workflow runs Terraform tests, provider-lock verification and a deployment matrix covering V2 HTTP with all seven languages, V1 Regional, V1 edge-optimized, V1 CORS, V1 path routing, handler timeouts, schedules, SQS, IAM policies, and V1/V2 authorizers. The API scenarios inspect the deployed API through an independent AWS CLI container, run the stored Bruno checks, and destroy the deployment. The ordinary API scenarios also update an imported source file and verify the changed responses. The CORS scenario invokes the managed V1 preflight and verifies actual proxy-response headers; the V2 scenario independently inspects the complete native CORS policy. Floci 1.7.0 persists V2 CORS but does not implement its native preflight response, and its V1 data plane routes the mock preflight but omits configured integration-response headers, so exact header mappings remain covered by Terraform contract tests. Floci also cannot delete preflight response resources directly, so the disposable CORS fixture forgets those children immediately before destroy and relies on parent REST API deletion to remove them. The timeout scenario independently checks deployed Lambda configuration before Bruno verifies the consumer-visible timeout responses. The IAM scenario enables Floci's policy evaluator, independently checks every role's managed and inline policy inventory, then uses the stored Bruno IAM requests to verify the global/local allow and deny matrix returned by three Lambda handlers. HTTP reports are retained even when a later step fails.

`make test-floci` runs all scenarios sequentially locally. Provider caching is optional:

```shell
TERRABLE_PROVIDER_CACHE_DIR="$PWD/.terrable/provider-cache" make test-floci
```

The Floci runner prepares the pinned AWS CLI image before creating test resources.
It reuses a cached image or pulls from public ECR, then falls back to the
[official Docker Hub mirror](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-docker.html)
at the identical digest if ECR is unavailable or throttled. If both registries fail,
the run stops before deployment. AWS CLI commands and test assertions are never
retried by this fallback.

Each scenario owns its emulator, network, state, source copy, build artifacts and reports. The harness attempts destroy on failure; if teardown fails, it retains the state and emulator and reports their location for recovery. Apply and destroy use `-parallelism=1` for a known Floci REST-method race; module consumers retain Terraform's normal parallelism.

The shared `scripts/test-floci.sh` runner selects the scenario once and owns engine setup, apply, command helpers, reports and cleanup. Each `tests/integration/floci/<fixture>/test.sh` keeps its configuration and test sequence beside the Terraform it exercises. Configuration selects a test function and, when needed, source-preparation and pre-destroy functions. REST and HTTP authorizers have separate test sequences, so their different status codes and Floci workarounds do not leak into the common lifecycle. The REST-only plan checker lives in the authorizer fixture too. To add a scenario, register its configuration function in the runner and add it to the CI matrix; put its assertions and updates in the fixture. Bruno continues to own HTTP assertions, and AWS CLI checks inspect deployed resource configuration independently.

### Provider lock files

The root and all Floci and real-AWS fixture lock files must contain the unpacked-package (`h1:`) checksums for `linux_amd64` (GitHub Actions/Intel) and `linux_arm64` (ARM containers, including Apple Silicon). Signed ZIP (`zh:`) checksums allow installation, but read-only init cannot save the platform's missing `h1:` checksum for subsequent validation. Keep `-lockfile=readonly` enabled in tests.

After changing provider versions, regenerate the platform checksums and synchronise the fixture:

```shell
./scripts/terraform.sh providers lock -platform=linux_amd64 -platform=linux_arm64
for fixture in tests/integration/{aws,floci}/*/.terraform.lock.hcl; do
  cp .terraform.lock.hcl "$fixture"
done
make test-locks
```

`scripts/test-provider-locks.sh` checks lockfile equality, then uses Terraform's [signed registry package verification](https://developer.hashicorp.com/terraform/cli/commands/providers/lock) in a disposable container to ensure neither architecture needs additional checksums. It downloads both architectures' packages without executing foreign binaries or modifying the checkout. `make test-all` runs this check before the suites.

### Behaviour integration tests

`Terrable Testing/API Requests` contains the shared V1/V2 GET/POST/PUT checks, including empty, JSON and Unicode request bodies. Each request checks the exact returned body and status plus the response content type. `Terrable Testing/Handler Timeouts` contains the global-fallback and handler-override timeout checks. `Terrable Testing/IAM Policies` contains the three handler-specific policy decision checks. The containerized Bruno runner selects the relevant folder, joins the disposable Floci network, and receives the deployed endpoint; no URL editing or host installation is needed.

For local use, open this checkout's `Terrable Testing` directory in Bruno. The requests are the same files CI runs; there is no generated collection or separate assertion script. `Test.base_url` is deliberately blank because each disposable deployment gets its own endpoint.

- Run `make test-floci` for every deployed scenario, or `./scripts/test-floci.sh http-api` for one. The runner supplies the endpoint, selects the appropriate folders, saves JUnit reports, and tears down the deployment.
- For a deployment you already have running, select the `Test` environment in Bruno and set `base_url` and `expected_prefix` to match that fixture. Run the matching folder; the folders target different fixture deployments and are not one collection-wide sequence.
- `./scripts/bruno.sh <api-endpoint> [expected-prefix]` runs `API Requests` against an existing fixture endpoint. `TERRABLE_BRUNO_FOLDER` selects another folder.
- `make test` runs only the fast unit checks; `make test-all` also verifies provider locks and runs every Floci scenario.

Each API-version scenario verifies the control-plane and observable behaviour:

1. Apply an ordinary consumer configuration.
2. Read the API through a separate AWS CLI container and verify its identity and API/protocol type; the V1 scenarios require their selected `REGIONAL` or `EDGE` configuration.
3. Call GET, POST and PUT with ordinary, empty, JSON and Unicode bodies and require their expected status, complete response body and content type.
4. Change an imported TypeScript file and apply again.
5. Call the same endpoints and require the updated response.
6. Destroy the deployment and clean up its disposable environment.

This proves that Terraform creates both public V1 endpoint types and the V2 API as callable APIs, routes each method to Lambda, packages imported code, deploys changes, and returns Lambda responses. It deliberately does not assert emulator resource IDs, Lambda ZIP hashes or refreshed-plan internals. Terraform contract tests separately cover private V1 configuration, validation, permissions and integration configuration.

The IAM scenario deploys three V2 handlers with different combinations of global and local managed and inline policies. An independent AWS CLI container requires the exact attached-policy ARNs and inline-policy names for each role. Each Lambda then asks Floci's enabled IAM evaluator for decisions on distinct actions, and Bruno requires all 24 expected handler identities, allows, and denials before the deployment is destroyed. This checks policy attachment and effective composition through the emulator while retaining the unit cases for malformed documents, name collisions, deduplication, and policy removal.

The V1/V2 authorizer collections require allowed GET, POST and DELETE requests to return the protected handler marker, not merely `200`. These run alongside denied/missing-token checks and the authorization-update scenario.

The `schedules` Floci scenario deploys a handler without HTTP routes, an enabled
rate rule with JSON input and a disabled cron rule. AWS CLI reads rules, targets
and the Lambda resource policy independently. The test waits for the real timer
to deliver the payload into Lambda logs, requires a no-drift plan, removes the
schedules while checking the function survives, then destroys the deployment.

The handler-timeouts scenario deploys two V2 handlers that each wait five seconds: one has a 2-second override and one inherits the module-wide 3-second timeout. An independent AWS CLI container first requires those exact deployed Lambda settings. Bruno first calls each handler with `?fast=true` (a 100ms wait) and requires `200` with the exact completion body, then calls it without the flag and requires `502`. A handler that cannot start or return a valid proxy response therefore fails the healthy check instead of passing as a timeout. The HTTP status alone does not identify the failure cause; the paired calls and independent timeout configuration check provide the evidence together.

The HTTP V2 fixture also independently inspects every route's integration target
and each Lambda invoke policy, then uses `HTTP Routing/Core` in Bruno to exercise
static, named, nested and greedy paths, `ANY` methods, query/path separation,
encoded parameter values and unmatched requests. It requires a no-drift plan after
HTTP and source-update checks. Terraform tests additionally reject malformed and
ambiguous route declarations and verify authorization overrides on named paths.

The `rest-api-paths` scenario independently inspects REST parent/child resources,
methods, Lambda integrations, per-path CORS responses and invocation permissions.
Stored `REST Routing` requests exercise literal, named, nested and greedy paths,
method selection, CORS, query/path separation and unmatched requests. The fixture
then removes one leaf and adds another; it verifies the new HTTP behavior, a new
stage deployment, and stable IDs for shared ancestors.
Floci omits integration timeouts, MOCK request templates/content handling, and
CORS response mappings from read-back. The route-update apply uses `-refresh=false`
after independent inspection because repairing those omitted response mappings
would call Floci's unsupported response-update APIs. The final refreshed plan
allows only those exact fixture-specific omissions; other changes fail. Its
undeletable CORS response children are forgotten only for removed parents and
final teardown; AWS CLI checks prove the actual parent resources were removed.
Floci also adds a synthetic `proxy` parameter to
literal/named routes, includes the entire request path in greedy values, and ignores
resource-name update patches. Shared HTTP checks still require the exact named
parameter values and correct route/handler selection. The native-only
`REST Routing/Parameter Shape` requests retain exact parameter counts, greedy
values and parent/descendant rename checks. Strict no-drift, parameter renames and
native response deletion remain real-AWS acceptance checks.

Floci 1.7.0's HTTP V2 router selects `ANY` before an explicit method at the same parameterized path.
Its fixture therefore inspects both deployed bindings but omits that one runtime
precedence probe. The unchanged assertion lives in `HTTP Routing/Method Precedence`
and runs as part of the full collection against AWS. This emulator result does not
establish native method precedence.

Run `make test-aws-http-paths` explicitly with `AWS_ACCESS_KEY_ID`,
`AWS_SECRET_ACCESS_KEY`, `AWS_REGION` and optional `AWS_SESSION_TOKEN` to exercise the
full routing collection on AWS. This creates billable disposable API Gateway,
Lambda, IAM and CloudWatch resources, independently inspects routes and invocation
policies, requires no drift, and destroys the fixture. Failed cleanup retains its
state for recovery. Ordinary CI only plans this fixture with mocked providers;
AWS runtime checks are opt-in.

Run `make test-aws-rest-paths` with the same credentials for REST V1. It inspects
the resource tree and every method/integration/preflight, then runs routing and
native preflight-header assertions before and after a leaf removal/addition and a
parent parameter rename. It requires stable IDs for retained and renamed resources,
a new deployment after route changes, strict no-drift plans and ordinary AWS
resource deletion. This lifecycle also creates billable disposable resources and
retains recovery state if cleanup fails; it uses no Floci cleanup exceptions.

V2 uses API Gateway payload format `2.0`; its fixture reads `event.requestContext.http.method`. V1 retains the payload 1.0 `event.httpMethod` contract. Floci exercises these same event shapes, so the HTTP tests no longer contain a payload-format fallback.

The fixtures intentionally use a relative local module source to test this checkout. Floci is useful behavioural evidence but does not prove complete AWS service parity, edge-optimized routing, or private VPC reachability. Private endpoint invocation and public endpoint migration checks still require future focused acceptance.

### Real-AWS ACM acceptance

ACM and Route53 are outside Floci's service surface. An opt-in real-AWS lifecycle requests and validates a certificate, passes its ARN through a second module instance in existing-certificate mode, independently reads the issued certificate and validation CNAME through the AWS CLI, requires an empty follow-up plan, and destroys both APIs, the CNAME, and certificate on exit.

Use a dedicated test subdomain in a public Route53 hosted zone and short-lived AWS credentials with ACM, Route53, API Gateway, and tagging permissions:

```shell
AWS_ACCESS_KEY_ID=... \
AWS_SECRET_ACCESS_KEY=... \
AWS_SESSION_TOKEN=... \
AWS_REGION=eu-west-2 \
TERRABLE_TEST_DOMAIN_NAME=terrable-acm.example.com \
TERRABLE_TEST_HOSTED_ZONE_ID=Z0123456789ABC \
make test-aws-acm
```

The command can wait several minutes for DNS validation. It is intentionally excluded from `make test-all` and pull-request CI because it creates real AWS resources and needs caller-owned credentials and DNS.

### Real-AWS custom-domain acceptance

`make test-aws-custom-domain` uses the same `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, optional `AWS_SESSION_TOKEN`, `AWS_REGION`, `TERRABLE_TEST_DOMAIN_NAME`, and `TERRABLE_TEST_HOSTED_ZONE_ID` environment variables as the ACM lifecycle. Use a dedicated, unused test domain in a caller-owned public Route53 zone. It requires Lambda, IAM, CloudWatch Logs, ACM, Route53, and API Gateway permissions, Docker or Podman, and host `curl`. These opt-in tests create billable AWS resources.

Run with `TERRABLE_TEST_API_VERSION=v2` (default), `v1` (Regional REST), and optionally `v1-edge` with `AWS_REGION=us-east-1` (Edge provisioning can take considerably longer). Each run creates a managed certificate/domain and a second API referencing that existing domain under `/existing`. It independently checks the issued certificate, TLS and endpoint type, both API/stage mappings, and DNS target outputs through the AWS CLI, calls both HTTPS paths with TLS verification using `curl --connect-to` (no public API DNS alias needed), requires a no-drift plan, and destroys the fixture. It checks domain removal through the AWS CLI. On cleanup failure it retains state and prints its location for recovery. Run these cases sequentially when using the same domain. Floci cannot prove certificate issuance or custom-domain TLS routing.


JUnit reports are retained beneath `.terrable/test-results/floci/<scenario>/`. The disposable test does not publish host ports or leave the API running.

**Runtime validation (31/08/2026):** both complete stock-Floci HTTP and REST lifecycles pass locally on Colima/Docker, including updated responses and destroy. A prior macOS/Podman source-update run failed when Floci restarted its Lambda runtime container; Docker is the verified local path. This local result does not establish a Linux CI result.

With Colima already running, select Docker explicitly:

```shell
DOCKER_CONTEXT=colima TERRABLE_CONTAINER_ENGINE=docker make test-all
```

### Authorization verification

Run `./scripts/test-floci.sh authorizers-v1` or `authorizers-v2` (also included in
`make test-all` and CI). Both independently inspect deployed authorizers, route
bindings and invocation permissions through AWS CLI, then use the stored Bruno
requests for allow/deny decisions, method overrides and authorization changes.
V2 requires a no-drift plan. V1 checks every planned change and permits only the
known default integration timeout read-back difference (0 versus 29000 ms); it
does not claim strict no drift. The real-AWS lifecycle requires strict no drift
for both APIs.

Pinned Floci 1.7.0 has explicit acceptance limits:

- Its dispatcher sends HEAD through GET. HEAD's public binding is inspected;
  public HEAD behavior is covered by the real-AWS fixture.
- REST Cognito enforcement is absent, and route scopes are not reliably retained.
  Floci checks Cognito configuration without scopes; token/signature/scope
  enforcement is verified on AWS. V2 missing-token rejection is checked in Bruno.
- REST DeleteAuthorizer is not implemented. Only the disposable fixture's
  authorizer child records are removed from Terraform state at teardown; Terraform
  destroys the API/functions and the isolated emulator is removed. Native
  authorizer deletion remains part of real-AWS acceptance.
- The fixture sets a nonempty environment to avoid Floci's existing empty-block
  read-back difference. Production configuration has no emulator-specific changes.

Run `make test-aws-authorizers` explicitly with `AWS_ACCESS_KEY_ID`,
`AWS_SECRET_ACCESS_KEY`, `AWS_REGION` and optional `AWS_SESSION_TOKEN`. This uses
pinned Terraform/AWS CLI/Node containers, creates disposable REST and HTTP APIs,
Cognito pools/domains/clients and Lambdas in a commercial AWS region, and may incur
AWS charges. The fixture owns these identities; the module consumes their ARNs/IDs.

AWS acceptance independently inspects authorizers, exercises valid/wrong-client/
wrong-issuer/insufficient-scope/tampered-signature tokens, public HEAD overrides,
Lambda modes, cache reuse and identity isolation, then changes authorization,
requires no drift and destroys all resources. Tokens and secrets are kept in a
private temporary directory and are not printed. Failed cleanup retains sensitive
state plus a cleanup log for recovery. An unrun AWS lifecycle is not evidence of
security enforcement, even when Terraform and Floci tests pass.

## Development approach

Every feature is delivered as one narrow observable behaviour:

1. **Red:** add a focused test and confirm it fails for the missing behaviour.
2. **Green:** add the smallest implementation that makes it pass.
3. **Refactor:** improve the implementation while keeping the suite green.

Pull requests record the red and green evidence, update user-facing documentation, and add Floci verification whenever infrastructure behavior changes. See [CONTRIBUTING.md](CONTRIBUTING.md) for the full working agreement.

## Roadmap

The project is progressing through independently testable vertical slices:

- [x] API Gateway v2 HTTP API creation and outputs.
- [x] Disposable Floci deployment with endpoint behaviour verification.
- [x] API Gateway V1 REST API creation with root methods.
- [x] Callable V1 root routes backed by Lambda proxy integrations and a deployment stage.
- [x] V2 HTTP API root, static, nested, named-parameter and greedy routes, shared Lambda packaging/IAM/logs, and automatic stage deployment.
- [x] Self-contained TypeScript packaging and deterministic deployment artifacts.
- [x] Global and per-handler managed and inline IAM application policies with Floci/Bruno acceptance coverage.
- [x] Module-wide Lambda timeout with per-handler overrides.
- [x] Module-wide and per-handler Lambda environment variables.
- [x] Managed DNS-validated or caller-owned existing ACM certificates.
- [x] Native V2 and managed V1 CORS preflight configuration, with explicit Lambda proxy response ownership for V1.
- [ ] Per-handler log retention and memory configuration.
- [x] Cognito and Lambda authorizers with handler defaults and per-method overrides.
- [ ] IAM route authorization.
- [x] Nested REST resources, named/greedy parameters and per-path CORS.
- [ ] Route53 API aliases.
- [ ] Real-AWS release integration tests and Terraform Registry publication.

Notable changes are tracked in [CHANGELOG.md](CHANGELOG.md).

## Contributing

Contributions and design discussion are welcome while the public interface is taking shape. Before opening a change:

1. Read [CONTRIBUTING.md](CONTRIBUTING.md).
2. Keep the change to one observable behaviour.
3. Run `make test-all`.
4. Include the failing and passing test evidence in the pull request.

## License

An open-source license has not yet been selected. A license will be added before the first public release; until then, the repository is available for evaluation and collaboration but should not be treated as a licensed release.
