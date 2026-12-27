use lambda_runtime::{run, service_fn, Error, LambdaEvent};
use serde_json::{json, Value};

mod message;

fn handle(event: &Value) -> Result<Value, Error> {
    let prefix = message::PREFIX;
    if let Some(records) = event.get("Records") {
        let records = records
            .as_array()
            .filter(|batch| !batch.is_empty())
            .ok_or("expected SQS records")?;
        for record in records {
            let id = record["messageId"].as_str().ok_or("missing messageId")?;
            let trace = record["messageAttributes"]["trace"]["stringValue"]
                .as_str()
                .ok_or("missing trace attribute")?;
            let body = record["body"].as_str().ok_or("missing body")?;
            println!("QUEUE|{prefix}|{id}|{trace}|{body}");
        }
    } else {
        let marker = event["marker"].as_str().ok_or("missing schedule marker")?;
        println!("TIMER|{prefix}|{marker}");
    }
    Ok(json!({ "batchItemFailures": [] }))
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Error> {
    run(service_fn(|event: LambdaEvent<Value>| async move {
        handle(&event.payload)
    }))
    .await
}
