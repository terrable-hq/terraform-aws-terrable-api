package example;

import java.util.Map;
import java.util.Objects;

public class Echo {
    public Map<String, Object> handle(Map<String, Object> event) {
        var request = (Map<?, ?>) event.get("requestContext");
        var http = (Map<?, ?>) request.get("http");
        var body = Objects.toString(event.get("body"), "");
        return Map.of(
            "statusCode", 200,
            "headers", Map.of("content-type", "text/plain"),
            "body", Message.PREFIX + ":" + http.get("method") + ":" + body
        );
    }
}
