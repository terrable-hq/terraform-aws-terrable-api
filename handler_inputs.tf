locals {
  # No top-level map conversion: HTTP objects may have different shapes per handler.
  handlers = {
    for name in try(keys(var.handlers), []) : name => {
      source                = try(tostring(var.handlers[name].source), "")
      runtime               = try(tostring(var.handlers[name].runtime), null)
      include               = try(toset(var.handlers[name].include), null)
      timeout               = try(tonumber(var.handlers[name].timeout), null)
      policies              = try(coalesce(tomap(var.handlers[name].policies), {}), {})
      inline_policies       = try(coalesce(tomap(var.handlers[name].inline_policies), {}), {})
      environment_variables = try(coalesce(tomap(var.handlers[name].environment_variables), {}), {})
      authorizer            = try(tostring(var.handlers[name].authorizer), null)
      scopes                = try(coalesce(tolist(var.handlers[name].scopes), []), [])
      sqs = {
        for input_name in try(keys(var.handlers[name].sqs), []) : input_name => {
          managed                            = try(coalesce(tobool(var.handlers[name].sqs[input_name].managed), false), false)
          fifo_queue                         = try(coalesce(tobool(var.handlers[name].sqs[input_name].fifo_queue), false), false)
          content_based_deduplication        = try(coalesce(tobool(var.handlers[name].sqs[input_name].content_based_deduplication), false), false)
          deduplication_scope                = try(coalesce(tostring(var.handlers[name].sqs[input_name].deduplication_scope), "queue"), "queue")
          fifo_throughput_limit              = try(coalesce(tostring(var.handlers[name].sqs[input_name].fifo_throughput_limit), "perQueue"), "perQueue")
          queue_arn                          = try(tostring(var.handlers[name].sqs[input_name].queue_arn), null)
          name                               = try(tostring(var.handlers[name].sqs[input_name].name), null)
          visibility_timeout_seconds         = try(tonumber(var.handlers[name].sqs[input_name].visibility_timeout_seconds), null)
          dead_letter_queue_arn              = try(tostring(var.handlers[name].sqs[input_name].dead_letter_queue_arn), null)
          max_receive_count                  = try(tonumber(var.handlers[name].sqs[input_name].max_receive_count), null)
          batch_size                         = try(coalesce(tonumber(var.handlers[name].sqs[input_name].batch_size), 10), 10)
          maximum_batching_window_in_seconds = try(coalesce(tonumber(var.handlers[name].sqs[input_name].maximum_batching_window_in_seconds), 0), 0)
          report_batch_item_failures         = try(coalesce(tobool(var.handlers[name].sqs[input_name].report_batch_item_failures), false), false)
          maximum_concurrency                = try(tonumber(var.handlers[name].sqs[input_name].maximum_concurrency), null)
          enabled                            = try(coalesce(tobool(var.handlers[name].sqs[input_name].enabled), true), true)
        }
      }
      http = {
        for method in try(keys(var.handlers[name].http), []) : method =>
        try(tostring(var.handlers[name].http[method].path), tostring(var.handlers[name].http[method]), "/")
      }
    }
  }

  http_route_inputs = flatten([
    for name, handler in local.handlers : [
      for method, path in handler.http : {
        key        = "${upper(method)} ${path == null ? "/" : path}"
        path       = path == null ? "/" : path
        method     = upper(method)
        handler    = name
        authorizer = try(tostring(var.handlers[name].http[method].authorizer), handler.authorizer)
        scopes = try(
          coalesce(tolist(var.handlers[name].http[method].scopes), []),
          try(tostring(var.handlers[name].http[method].authorizer), handler.authorizer) == handler.authorizer ? handler.scopes : []
        )
      }
    ]
  ])
  # Group before validating duplicates, so callers get a variable diagnostic.
  http_route_groups = { for route in local.http_route_inputs : route.key => route... }
  http_routes       = { for key, routes in local.http_route_groups : key => routes[0] }
}
