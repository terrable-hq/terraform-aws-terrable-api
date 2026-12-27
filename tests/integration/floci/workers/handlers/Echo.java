package example;

import java.util.List;
import java.util.Map;
import java.util.Objects;

public class Echo {
    public Map<String, Object> handle(Map<String, Object> event) {
        if (event.containsKey("Records")) {
            var records = (List<?>) event.get("Records");
            if (records.isEmpty()) throw new IllegalArgumentException("Empty SQS batch");
            for (var item : records) {
                var record = (Map<?, ?>) item;
                var attributes = (Map<?, ?>) record.get("messageAttributes");
                var trace = (Map<?, ?>) attributes.get("trace");
                System.out.println(String.join("|", "QUEUE", Message.PREFIX,
                    text(record, "messageId"), text(trace, "stringValue"), text(record, "body")));
            }
        } else {
            System.out.println("TIMER|" + Message.PREFIX + "|" + text(event, "marker"));
        }
        return Map.of("batchItemFailures", List.of());
    }

    private static String text(Map<?, ?> object, String key) {
        return (String) Objects.requireNonNull(object.get(key), key);
    }
}
