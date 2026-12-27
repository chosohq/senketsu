# AWS bridge adapter

Use the Blood SDK through the bridge. This package maps bridge requests to the AWS SDK for Go v2; the SDK resolves credentials, signs requests and validates service responses. It does not provision infrastructure.

## Configure one workload per service

- Set `AWS_REGION` to the [Terraform deployment](../../../deploy/aws) region. Use the SDK [default credential chain](https://docs.aws.amazon.com/sdk-for-go/v2/developer-guide/configure-gosdk.html), preferably an ECS task role, EKS Pod Identity, EKS IRSA (`AWS_ROLE_ARN`, `AWS_WEB_IDENTITY_TOKEN_FILE`) or an EC2 instance profile. Trust only the workload's own environment and SDK profiles. Never pass credentials through the bindings or the Blood API.
- Supply that service's `bindings` entries from `deploy/aws/outputs.tf`: S3 bucket name, SNS topic ARN, SQS subscription URL, Secrets Manager secret ARN. Use the same account and region. The adapter ignores custom API endpoint overrides, disallows redirects and supports standard AWS endpoints, not local emulators or custom origins.
- Review and attach only the service's `service_policies` output to its role. The output **is not a grant**. Allow `s3:ListBucket` on each bucket, `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on its objects, `sns:Publish` on the topic, `sqs:ReceiveMessage`, `sqs:DeleteMessage`, `sqs:ChangeMessageVisibility` on the queue, and `secretsmanager:GetSecretValue` on the secret, only where applicable. SNS delivery uses the existing source-restricted queue policy, not a publisher role's `sqs:SendMessage`.
- Verify [effective KMS permissions](https://docs.aws.amazon.com/sns/latest/dg/sns-key-management.html) for `kms:GenerateDataKey*` and `kms:Decrypt` via SNS. The default `alias/aws/sns` key policy covers authorized same-account use via SNS. Customer-managed keys need their own scoped permissions and key policy; a customer-managed Secrets Manager key also needs `kms:Decrypt`.

## Wire behavior and limits

- S3 accepts at most 4 MiB per read/write. Create-only writes send `If-None-Match: *`; a failed precondition means the object exists. A competing write can instead cause a temporary conflict. Deletes follow S3's idempotent semantics. Listing requests one page (default 100, maximum 1,000); resume with the opaque cursor and the same prefix.
- SNS accepts text, so the adapter publishes the standard padded base64 representation of **1–262,144 bytes**. Keep `raw_message_delivery = true` and set `maximum_message_size` on the SNS topic to at least **349,528** bytes to accommodate the encoding. The 256 KiB SNS default only fits 192 KiB of raw data. [Larger topics](https://docs.aws.amazon.com/sns/latest/dg/large-message-payloads.html) permit up to 100 subscriptions and only SQS, Lambda and Firehose endpoints.
- SQS short-polls one message with the deployment's default zero receive wait. An empty poll can occur even with messages queued. Publish returns the SNS ID; pull returns the distinct SQS message ID, stable across redelivery, and a fresh opaque receipt. Ack deletes by receipt. Retry sets visibility to zero. Delivery is at least once; handlers must tolerate duplicates. Malformed messages are not acknowledged and remain subject to the queue's redrive policy.
- Secrets Manager reads `AWSCURRENT` on each call (string or binary; maximum 64 KiB). Populate the first version separately. The adapter disables SDK logging and returns only bridge errors, never raw AWS diagnostics. Base64 is not encryption; protect bridge traffic and do not log payloads or receipts.

From `providers/bridge`, run `go test ./awsprovider`. Tests use the official clients with synthetic credentials and an in-memory HTTP transport. They do not verify live IAM, provisioning or delivery.
