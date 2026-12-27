using System;
using System.Text.Json;
using Amazon.Lambda.Core;
using Amazon.Lambda.Serialization.SystemTextJson;

[assembly: LambdaSerializer(typeof(DefaultLambdaJsonSerializer))]

namespace Api;

public class Echo
{
    public object Handle(JsonElement request)
    {
        if (request.TryGetProperty("Records", out var records))
        {
            if (records.GetArrayLength() == 0)
                throw new JsonException("Empty SQS batch");
            foreach (var record in records.EnumerateArray())
            {
                var id = record.GetProperty("messageId").GetString();
                var trace = record.GetProperty("messageAttributes").GetProperty("trace").GetProperty("stringValue").GetString();
                var body = record.GetProperty("body").GetString();
                Console.WriteLine($"QUEUE|{Message.Prefix}|{id}|{trace}|{body}");
            }
        }
        else
        {
            var marker = request.GetProperty("marker").GetString();
            Console.WriteLine($"TIMER|{Message.Prefix}|{marker}");
        }
        return new { batchItemFailures = Array.Empty<object>() };
    }
}
