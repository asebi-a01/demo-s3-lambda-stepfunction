# demo-s3-lambda-stepfunction

A demo of an AWS serverless architecture that triggers on S3 file uploads and chains EventBridge → Step Functions → Lambda, saving the result to a separate S3 bucket.

---

## Architecture Overview

```
[Local]                 [AWS]
upload_to_s3.py
       |
       | PutObject
       ▼
myapp-demo-s3-receive-bucket
       |
       | Object Created event
       ▼
EventBridge (Rule)
       |
       | StartExecution
       ▼
Step Functions (State Machine)
       |
       | Lambda:Invoke
       ▼
myapp-demo-hello-lambda
       |
       | PutObject ("hello <timestamp>")
       ▼
myapp-demo-s3-lambda-post-bucket
```

---

## Directory Structure

```
.
├── upload_to_s3.py          # Local script to upload a file to S3 (trigger)
└── terraform/
    ├── main.tf              # AWS resource definitions
    ├── iam.tf               # IAM roles and policies
    ├── variables.tf         # Variable definitions
    ├── outputs.tf           # Output values
    └── lambda/
        └── handler.py       # Lambda function code
```

---

## Terraform Code Walkthrough

### variables.tf

```hcl
variable "aws_region" {
  default = "ap-northeast-1"
}
variable "receive_bucket_name" {
  default = "myapp-demo-s3-receive-bucket"
}
variable "post_bucket_name" {
  default = "myapp-demo-s3-lambda-post-bucket"
}
```

Bucket names and region are defined as variables. You can override them at apply time, e.g. `terraform apply -var="aws_region=us-east-1"`.

---

### main.tf

#### Provider Configuration

```hcl
terraform {
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 5.0" }
    archive = { source = "hashicorp/archive", version = "~> 2.0" }
  }
}
provider "aws" {
  region = var.aws_region
}
```

- `aws` provider: creates and manages AWS resources
- `archive` provider: packages the Lambda function into a zip file automatically

#### S3 Buckets

```hcl
resource "aws_s3_bucket" "receive" {
  bucket        = var.receive_bucket_name
  force_destroy = true
}

resource "aws_s3_bucket" "post" {
  bucket        = var.post_bucket_name
  force_destroy = true
}
```

- `receive`: the bucket that triggers the pipeline on file upload
- `post`: the bucket where Lambda writes its output
- `force_destroy = true`: allows `terraform destroy` to delete the bucket even if it contains objects (suitable for demo use)

#### S3 → EventBridge Notification

```hcl
resource "aws_s3_bucket_notification" "receive_eventbridge" {
  bucket      = aws_s3_bucket.receive.id
  eventbridge = true
}
```

By default, S3 does not forward events to EventBridge. This resource enables that forwarding. The single line `eventbridge = true` is the key setting.

#### Lambda Function

```hcl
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
```

- `data "archive_file"`: automatically zips `handler.py` — no manual packaging needed
- `source_code_hash`: detects code changes; updating `handler.py` and running `terraform apply` will automatically redeploy the function
- `environment.variables`: passes the destination bucket name as an environment variable, avoiding hardcoded values in the function code

#### Step Functions State Machine

```hcl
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
```

The state machine is defined using Amazon States Language (ASL).

- `StartAt`: the name of the first state to execute
- `Type = "Task"`: a state type that calls an external service
- `Resource = "arn:aws:states:::lambda:invoke"`: the built-in ARN for invoking Lambda
- `"Payload.$" = "$"`: passes the entire EventBridge event as the Lambda payload (`$` refers to the full state machine input)
- `ResultPath = "$.lambdaResult"`: merges the Lambda return value into the input under the `lambdaResult` key, making it available to subsequent states
- `End = true`: terminates the execution after this state

#### EventBridge Rule and Target

```hcl
resource "aws_cloudwatch_event_rule" "s3_put" {
  name = "myapp-demo-s3-put-rule"

  event_pattern = jsonencode({
    source        = ["aws.s3"]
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
```

- `event_pattern`: filters events to only match `source = "aws.s3"`, `detail-type = "Object Created"`, and the specific receive bucket
- `aws_cloudwatch_event_target`: routes matched events to Step Functions; `role_arn` grants EventBridge permission to start executions

---

### iam.tf

In AWS, each service must be explicitly granted permission to call other services via IAM roles. This configuration creates three roles.

#### 1. Lambda Execution Role (`myapp-demo-lambda-exec-role`)

| Permission | Target | Purpose |
|------------|--------|---------|
| `s3:PutObject` | post bucket | Write output files |
| `logs:CreateLogGroup` etc. | CloudWatch Logs | Write execution logs |

`PutObject` is scoped to only the destination bucket, following the principle of least privilege.

#### 2. Step Functions Execution Role (`myapp-demo-sfn-exec-role`)

| Permission | Target | Purpose |
|------------|--------|---------|
| `lambda:InvokeFunction` | hello Lambda | Invoke the Lambda function |

Scoped to the specific Lambda ARN only.

#### 3. EventBridge Execution Role (`myapp-demo-eventbridge-exec-role`)

| Permission | Target | Purpose |
|------------|--------|---------|
| `states:StartExecution` | state machine | Start Step Functions execution |

Scoped to the specific state machine ARN only.

---

## Lambda Function Code (`lambda/handler.py`)

```python
def lambda_handler(event, context):
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    message = f"hello {now}"

    filename = f"output_{now.replace(':', '-')}.txt"

    s3 = boto3.client("s3", region_name=REGION)
    s3.put_object(
        Bucket=DEST_BUCKET,
        Key=filename,
        Body=message.encode("utf-8"),
        ContentType="text/plain",
    )
```

- `event`: the payload passed from Step Functions (contains the EventBridge S3 event)
- `datetime.now(timezone.utc)`: retrieves the current time in UTC
- `:` replaced with `-` in the filename: while `:` is valid in S3 keys, replacing it avoids filename issues when downloading
- `DEST_BUCKET`: read from the environment variable set by Terraform (`myapp-demo-s3-lambda-post-bucket`)

**Example output:**
```
hello 2026-04-08T12:34:56Z
```
Filename: `output_2026-04-08T12-34-56Z.txt`

---

## Upload Script (`upload_to_s3.py`)

```python
def generate_random_numbers(count: int = 20) -> str:
    numbers = [str(random.randint(0, 9999)) for _ in range(count)]
    return "\n".join(numbers)

def upload_to_s3():
    content = generate_random_numbers()
    filename = "random_numbers_" + "".join(random.choices(string.ascii_lowercase, k=6)) + ".txt"
    s3.put_object(Bucket=BUCKET_NAME, Key=filename, Body=content.encode("utf-8"))
```

- Generates 20 random numbers between 0 and 9999 and uploads them as a text file to S3
- A random 6-character suffix (e.g. `random_numbers_axktzp.txt`) ensures each run creates a new file rather than overwriting the previous one
- This upload fires an EventBridge event that kicks off the entire pipeline

---

## Setup

### Prerequisites

- Terraform >= 1.0
- AWS CLI (logged in via SSO)
- Python 3.x

### Deploy

```bash
# Set your AWS profile
export AWS_PROFILE=admin

# Provision infrastructure with Terraform
cd terraform
terraform init
terraform apply
```

### Run the Upload Script

```bash
cd ..
python -m venv .venv
source .venv/bin/activate
pip install boto3

python upload_to_s3.py
```

### Verify the Result

```bash
# Check that an output file was created
aws s3 ls s3://myapp-demo-s3-lambda-post-bucket/

# Read the file contents
aws s3 cp s3://myapp-demo-s3-lambda-post-bucket/<filename> -
```

### Teardown

```bash
cd terraform
terraform destroy
```

---

## AWS Resources Created

| Resource | Name |
|----------|------|
| S3 bucket (receive) | myapp-demo-s3-receive-bucket |
| S3 bucket (output) | myapp-demo-s3-lambda-post-bucket |
| EventBridge rule | myapp-demo-s3-put-rule |
| Step Functions state machine | myapp-demo-state-machine |
| Lambda function | myapp-demo-hello-lambda |
| IAM role | myapp-demo-lambda-exec-role |
| IAM role | myapp-demo-sfn-exec-role |
| IAM role | myapp-demo-eventbridge-exec-role |
