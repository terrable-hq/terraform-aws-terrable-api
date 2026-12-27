require_relative "message"

def handler(event:, context:)
  if event.key?("Records")
    records = event.fetch("Records")
    raise ArgumentError, "empty SQS batch" if records.empty?

    records.each do |record|
      trace = record.fetch("messageAttributes").fetch("trace").fetch("stringValue")
      puts ["QUEUE", PREFIX, record.fetch("messageId"), trace, record.fetch("body")].join("|")
    end
  else
    puts "TIMER|#{PREFIX}|#{event.fetch('marker')}"
  end
  { batchItemFailures: [] }
end
