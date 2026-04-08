variable "aws_region" {
  default = "ap-northeast-1"
}

variable "receive_bucket_name" {
  default = "myapp-demo-s3-receive-bucket"
}

variable "post_bucket_name" {
  default = "myapp-demo-s3-lambda-post-bucket"
}
