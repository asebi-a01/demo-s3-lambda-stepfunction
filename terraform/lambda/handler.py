import boto3
import os
from datetime import datetime, timezone

DEST_BUCKET = os.environ["DEST_BUCKET"]
REGION = os.environ.get("AWS_REGION", "ap-northeast-1")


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

    print(message)
    print(f"Saved to s3://{DEST_BUCKET}/{filename}")

    return {
        "statusCode": 200,
        "message": message,
        "output_file": f"s3://{DEST_BUCKET}/{filename}",
    }
