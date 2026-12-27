package awsprovider

import (
	"context"
	"regexp"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/sns"
	"github.com/aws/aws-sdk-go-v2/service/sqs"
	"github.com/chosohq/senketsu/providers/bridge/contract"
)

const maxMessageBytes = 256 << 10

var queueURL = regexp.MustCompile(`^https://sqs\.[a-z0-9-]+\.amazonaws\.com(\.cn)?/[0-9]{12}/[a-z0-9-]{1,80}$`)

func (p *provider) publish(ctx context.Context, name, data string) (contract.Response, error) {
	if _, err := decode(data, maxMessageBytes); err != nil || data == "" {
		return contract.Response{}, contract.ErrInvalid
	}
	out, err := p.topics.Publish(ctx, &sns.PublishInput{TopicArn: &name, Message: &data})
	if err != nil {
		return contract.Response{}, serviceError(err)
	}
	id := aws.ToString(out.MessageId)
	if id == "" || len(id) > 100 {
		return contract.Response{}, contract.ErrUnavailable
	}
	return contract.Response{ID: id}, nil
}

func (p *provider) subscription(ctx context.Context, name, action, token string) (contract.Response, error) {
	if !queueURL.MatchString(name) {
		return contract.Response{}, contract.ErrInvalid
	}
	if action == "pull" {
		out, err := p.queues.ReceiveMessage(ctx, &sqs.ReceiveMessageInput{
			QueueUrl: &name, MaxNumberOfMessages: 1, WaitTimeSeconds: 0,
		})
		if err != nil {
			cause := serviceError(err)
			if cause == contract.ErrNotFound {
				cause = contract.ErrUnavailable
			}
			return contract.Response{}, cause
		}
		if len(out.Messages) == 0 {
			return contract.Response{}, contract.ErrNotFound
		}
		msg := out.Messages[0]
		id, receipt, data := aws.ToString(msg.MessageId), aws.ToString(msg.ReceiptHandle), aws.ToString(msg.Body)
		if len(out.Messages) != 1 || id == "" || len(id) > 100 || receipt == "" || len(receipt) > 1024 || data == "" {
			return contract.Response{}, contract.ErrUnavailable
		}
		if _, err := decode(data, maxMessageBytes); err != nil {
			return contract.Response{}, contract.ErrUnavailable
		}
		return contract.Response{ID: id, Token: receipt, Data: data}, nil
	}
	if token == "" || len(token) > 1024 {
		return contract.Response{}, contract.ErrInvalid
	}
	switch action {
	case "ack":
		_, err := p.queues.DeleteMessage(ctx, &sqs.DeleteMessageInput{QueueUrl: &name, ReceiptHandle: &token})
		return contract.Response{}, serviceError(err)
	case "retry":
		_, err := p.queues.ChangeMessageVisibility(ctx, &sqs.ChangeMessageVisibilityInput{
			QueueUrl: &name, ReceiptHandle: &token, VisibilityTimeout: 0,
		})
		return contract.Response{}, serviceError(err)
	}
	return contract.Response{}, contract.ErrInvalid
}
