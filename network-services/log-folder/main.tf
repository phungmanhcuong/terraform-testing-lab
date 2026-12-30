# A network that writes its flow logs into a bucket.

variable "name" {
  type = string
}

variable "traffic" {
  type    = string
  default = "ALL"
}

resource "aws_vpc" "main" {
  cidr_block = "10.0.0.0/16"
}

resource "aws_s3_bucket" "logs" {
  bucket        = "${var.name}-flow-logs"
  force_destroy = true
}

resource "aws_flow_log" "main" {
  vpc_id               = aws_vpc.main.id
  traffic_type         = var.traffic
  log_destination_type = "s3"
  log_destination      = aws_s3_bucket.logs.arn
}

data "aws_s3_objects" "logs" {
  bucket     = aws_s3_bucket.logs.id
  depends_on = [aws_flow_log.main]
}

output "files" {
  value = data.aws_s3_objects.logs.keys
}
