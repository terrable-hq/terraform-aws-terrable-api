resource "terraform_data" "queue" {
  input = "arn:aws:sqs:us-east-1:123456789012:existing"
}
resource "terraform_data" "dead_letter_queue" {
  input = "arn:aws:sqs:us-east-1:123456789012:failed"
}
module "api" {
  source   = "../../.."
  api_name = "computed-sqs-arns"
  handlers = {
    Worker = {
      source = "worker.js"
      sqs = {
        orders = {
          managed               = true
          max_receive_count     = 5
          dead_letter_queue_arn = terraform_data.dead_letter_queue.output
        }
        refunds = { managed = false, queue_arn = terraform_data.queue.output }
      }
    }
  }
}
