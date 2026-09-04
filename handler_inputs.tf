locals {
  # No top-level map conversion: HTTP objects may have different shapes per handler.
  handlers = {
    for name in try(keys(var.handlers), []) : name => {
      source                = try(tostring(var.handlers[name].source), "")
      timeout               = try(tonumber(var.handlers[name].timeout), null)
      policies              = try(coalesce(tomap(var.handlers[name].policies), {}), {})
      inline_policies       = try(coalesce(tomap(var.handlers[name].inline_policies), {}), {})
      environment_variables = try(coalesce(tomap(var.handlers[name].environment_variables), {}), {})
      authorizer            = try(tostring(var.handlers[name].authorizer), null)
      scopes                = try(coalesce(tolist(var.handlers[name].scopes), []), [])
      http = {
        for method in try(keys(var.handlers[name].http), []) : method =>
        try(tostring(var.handlers[name].http[method].path), tostring(var.handlers[name].http[method]), "/")
      }
    }
  }

  http_route_inputs = flatten([
    for name, handler in local.handlers : [
      for method, path in handler.http : {
        key        = "${upper(method)} ${coalesce(path, "/")}"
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
