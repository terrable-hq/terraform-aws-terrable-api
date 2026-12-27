package main

import (
	"errors"
	"fmt"

	"github.com/aws/aws-lambda-go/events"
	"github.com/aws/aws-lambda-go/lambda"
)

type workerEvent struct {
	events.SQSEvent
	Marker string `json:"marker"`
}

func main() {
	lambda.Start(echo)
}

func echo(event workerEvent) (events.SQSEventResponse, error) {
	if event.Marker != "" {
		fmt.Printf("TIMER|%s|%s\n", prefix, event.Marker)
	} else if len(event.Records) == 0 {
		return events.SQSEventResponse{}, errors.New("missing schedule marker or SQS records")
	}
	for _, record := range event.Records {
		trace := record.MessageAttributes["trace"].StringValue
		if record.MessageId == "" || trace == nil || record.Body == "" {
			return events.SQSEventResponse{}, errors.New("incomplete SQS record")
		}
		fmt.Printf("QUEUE|%s|%s|%s|%s\n", prefix, record.MessageId, *trace, record.Body)
	}
	return events.SQSEventResponse{BatchItemFailures: []events.SQSBatchItemFailure{}}, nil
}
