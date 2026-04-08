output "receive_bucket" {
  value = aws_s3_bucket.receive.bucket
}

output "post_bucket" {
  value = aws_s3_bucket.post.bucket
}

output "lambda_function_name" {
  value = aws_lambda_function.hello.function_name
}

output "state_machine_arn" {
  value = aws_sfn_state_machine.main.arn
}

output "eventbridge_rule_name" {
  value = aws_cloudwatch_event_rule.s3_put.name
}
