require_relative "message"

def handler(event:, context:)
  method = event.fetch("requestContext").fetch("http").fetch("method")
  {
    statusCode: 200,
    headers: { "content-type" => "text/plain" },
    body: "#{PREFIX}:#{method}:#{event['body']}"
  }
end
