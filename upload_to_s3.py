import boto3
import random
import string
import os

BUCKET_NAME = "myapp-demo-s3-receive-bucket"
REGION = "ap-northeast-1"


def generate_random_numbers(count: int = 20) -> str:
    numbers = [str(random.randint(0, 9999)) for _ in range(count)]
    return "\n".join(numbers)


def upload_to_s3():
    content = generate_random_numbers()
    filename = "random_numbers_" + "".join(random.choices(string.ascii_lowercase, k=6)) + ".txt"

    print(f"Generated content:\n{content}\n")
    print(f"Uploading to s3://{BUCKET_NAME}/{filename} ...")

    s3 = boto3.client("s3", region_name=REGION)
    s3.put_object(
        Bucket=BUCKET_NAME,
        Key=filename,
        Body=content.encode("utf-8"),
        ContentType="text/plain",
    )

    print(f"Done! File uploaded: {filename}")


if __name__ == "__main__":
    upload_to_s3()
