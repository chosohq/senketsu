package gcpprovider

import (
	"context"
	"time"

	"github.com/chosohq/senketsu/providers/bridge/contract"
	"google.golang.org/api/pubsub/v1"
)

func (p *provider) publish(ctx context.Context, name, data string) (contract.Response, error) {
	if _, ok := decode(data, maxMessage); !ok || data == "" {
		return contract.Response{}, contract.ErrInvalid
	}
	result, err := p.broker.Topics.Publish(name, &pubsub.PublishRequest{
		Messages: []*pubsub.PubsubMessage{{Data: data}},
	}).Context(ctx).Do()
	if err != nil {
		return contract.Response{}, cloudError(err)
	}
	if result == nil || len(result.MessageIds) != 1 || result.MessageIds[0] == "" || len(result.MessageIds[0]) > maxToken {
		return contract.Response{}, contract.ErrUnavailable
	}
	return contract.Response{ID: result.MessageIds[0]}, nil
}

func (p *provider) subscription(ctx context.Context, name, action, token string) (contract.Response, error) {
	subs := p.broker.Subscriptions
	if action == "pull" {
		ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
		defer cancel()
		result, err := subs.Pull(name, &pubsub.PullRequest{
			MaxMessages: 1, ReturnImmediately: true,
		}).Fields("receivedMessages(ackId,message(messageId,data))").Context(ctx).Do()
		if err != nil {
			cause := cloudError(err)
			if cause == contract.ErrNotFound {
				cause = contract.ErrUnavailable
			}
			return contract.Response{}, cause
		}
		if result == nil || len(result.ReceivedMessages) > 1 {
			return contract.Response{}, contract.ErrUnavailable
		}
		if len(result.ReceivedMessages) == 0 {
			return contract.Response{}, contract.ErrNotFound
		}
		m := result.ReceivedMessages[0]
		if m == nil || m.Message == nil || m.AckId == "" || len(m.AckId) > maxToken {
			return contract.Response{}, contract.ErrUnavailable
		}
		id := m.Message.MessageId
		if _, ok := decode(m.Message.Data, maxMessage); !ok || id == "" || len(id) > maxToken {
			return contract.Response{}, contract.ErrUnavailable
		}
		return contract.Response{ID: id, Token: m.AckId, Data: m.Message.Data}, nil
	}
	if token == "" || len(token) > maxToken {
		return contract.Response{}, contract.ErrInvalid
	}
	switch action {
	case "ack":
		_, err := subs.Acknowledge(name, &pubsub.AcknowledgeRequest{AckIds: []string{token}}).Context(ctx).Do()
		return contract.Response{}, cloudError(err)
	case "retry":
		_, err := subs.ModifyAckDeadline(name, &pubsub.ModifyAckDeadlineRequest{
			AckIds: []string{token}, AckDeadlineSeconds: 0, ForceSendFields: []string{"AckDeadlineSeconds"},
		}).Context(ctx).Do()
		return contract.Response{}, cloudError(err)
	default:
		return contract.Response{}, contract.ErrInvalid
	}
}
