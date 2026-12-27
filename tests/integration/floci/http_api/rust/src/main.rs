use lambda_http::{run, service_fn, Error, Request, Response};

mod message;

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Error> {
    run(service_fn(|request: Request| async move {
        let payload = std::str::from_utf8(request.body().as_ref())?;
        let body = format!("{}:{}:{payload}", message::PREFIX, request.method());
        Ok::<_, Error>(
            Response::builder()
                .header("content-type", "text/plain")
                .body(body)?,
        )
    }))
    .await
}
