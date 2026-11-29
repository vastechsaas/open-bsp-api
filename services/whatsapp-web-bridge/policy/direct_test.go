package main

import (
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"testing"
)

func TestOpenBSPDirectPolicyOnly(t *testing.T) {
	for _, server := range []string{types.GroupServer, types.BroadcastServer, types.NewsletterServer, "invalid.example"} {
		t.Run(server, func(t *testing.T) {
			// No client, store, receiver or network exists. Any attempt to process
			// these messages beyond the ingress policy would fail this test.
			manager := &Manager{}
			session := &Session{Address: "923001234567"}
			event := &events.Message{Info: types.MessageInfo{MessageSource: types.MessageSource{Chat: types.NewJID("123456789", server)}}}
			manager.handleMessage(session, event)
		})
	}
}
