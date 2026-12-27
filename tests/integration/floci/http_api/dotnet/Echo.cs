using System.Collections.Generic;
using System.Text.Json;
using Amazon.Lambda.Core;
using Amazon.Lambda.Serialization.SystemTextJson;

[assembly: LambdaSerializer(typeof(DefaultLambdaJsonSerializer))]

namespace Api;

public class Echo
{
    public object Handle(JsonElement request)
    {
        var method = request.GetProperty("requestContext").GetProperty("http").GetProperty("method").GetString();
        var body = request.TryGetProperty("body", out var value) ? value.GetString() : "";
        return new
        {
            statusCode = 200,
            headers = new Dictionary<string, string> { ["content-type"] = "text/plain" },
            body = $"{Message.Prefix}:{method}:{body}"
        };
    }
}
