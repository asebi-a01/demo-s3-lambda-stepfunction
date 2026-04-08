terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# ─────────────────────────────────────────────
# S3 buckets
# ─────────────────────────────────────────────
resource "aws_s3_bucket" "receive" {
  bucket        = var.receive_bucket_name
  force_destroy = true
}

resource "aws_s3_bucket" "post" {
  bucket        = var.post_bucket_name
  force_destroy = true
}

# EventBridge needs S3 to send events via EventBridge (not SNS)
resource "aws_s3_bucket_notification" "receive_eventbridge" {
  bucket      = aws_s3_bucket.receive.id
  eventbridge = true
}

# ─────────────────────────────────────────────
# Lambda
# ─────────────────────────────────────────────
data "archive_file" "lambda_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/handler.py"
  output_path = "${path.module}/lambda/handler.zip"
}

resource "aws_lambda_function" "hello" {
  function_name    = "myapp-demo-hello-lambda"
  filename         = data.archive_file.lambda_zip.output_path
  source_code_hash = data.archive_file.lambda_zip.output_base64sha256
  handler          = "handler.lambda_handler"
  runtime          = "python3.12"
  role             = aws_iam_role.lambda_exec.arn
  timeout          = 30

  environment {
    variables = {
      DEST_BUCKET = aws_s3_bucket.post.bucket
    }
  }
}

# ─────────────────────────────────────────────
# Step Functions
# ─────────────────────────────────────────────
resource "aws_sfn_state_machine" "main" {
  name     = "myapp-demo-state-machine"
  role_arn = aws_iam_role.sfn_exec.arn

  definition = jsonencode({
    Comment = "Invoke hello Lambda when a file is uploaded to receive bucket"
    StartAt = "InvokeLambda"
    States = {
      InvokeLambda = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = aws_lambda_function.hello.arn
          "Payload.$"  = "$"
        }
        ResultPath = "$.lambdaResult"
        End        = true
      }
    }
  })
}

# ─────────────────────────────────────────────
# EventBridge rule: S3 PutObject → Step Functions
# ─────────────────────────────────────────────
resource "aws_cloudwatch_event_rule" "s3_put" {
  name        = "myapp-demo-s3-put-rule"
  description = "Trigger Step Functions on S3 PutObject in receive bucket"

  event_pattern = jsonencode({
    source      = ["aws.s3"]
    "detail-type" = ["Object Created"]
    detail = {
      bucket = {
        name = [var.receive_bucket_name]
      }
    }
  })
}

resource "aws_cloudwatch_event_target" "sfn" {
  rule     = aws_cloudwatch_event_rule.s3_put.name
  arn      = aws_sfn_state_machine.main.arn
  role_arn = aws_iam_role.eventbridge_exec.arn
}
