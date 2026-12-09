package events

import (
	"encoding/json"
	"testing"
	"time"
)

func TestDecodeAs(t *testing.T) {
	payload := CalibrationPhaseEvent{From: "Idle", To: "ChargeToFull", Message: "charging", Ts: 123}
	data, err := json.Marshal(payload)
	if err != nil {
		t.Fatal(err)
	}
	decoded, err := DecodeAs[CalibrationPhaseEvent](Event{Name: CalibrationPhase, Data: data})
	if err != nil {
		t.Fatal(err)
	}
	if decoded != payload {
		t.Fatalf("decoded payload = %+v, want %+v", decoded, payload)
	}

	empty, err := DecodeAs[CalibrationPhaseEvent](Event{Name: CalibrationPhase})
	if err != nil {
		t.Fatal(err)
	}
	if empty != (CalibrationPhaseEvent{}) {
		t.Fatalf("empty payload decoded as %+v, want zero value", empty)
	}
	if _, err := DecodeAs[CalibrationPhaseEvent](Event{Data: json.RawMessage(`{"ts":`)}); err == nil {
		t.Fatal("malformed payload should return an error")
	}
}

func TestEventHubPublishSubscribeUnsubscribe(t *testing.T) {
	hub := NewEventHub()
	ch := hub.Subscribe()
	hub.Publish(CalibrationAction, CalibrationActionEvent{Action: "Start", Ts: 1})

	select {
	case event := <-ch:
		if event.Name != CalibrationAction {
			t.Fatalf("event name = %q, want %q", event.Name, CalibrationAction)
		}
		payload, err := DecodeAs[CalibrationActionEvent](event)
		if err != nil {
			t.Fatal(err)
		}
		if payload.Action != "Start" || payload.Ts != 1 {
			t.Fatalf("payload = %+v", payload)
		}
	case <-time.After(time.Second):
		t.Fatal("subscriber did not receive published event")
	}

	hub.Unsubscribe(ch)
	if _, open := <-ch; open {
		t.Fatal("unsubscribe should close the subscriber channel")
	}
	hub.Publish(CalibrationAction, CalibrationActionEvent{Action: "Cancel", Ts: 2})
}

func TestEventHubDropsEventsForSlowSubscriber(t *testing.T) {
	hub := NewEventHub()
	ch := hub.Subscribe()
	defer hub.Unsubscribe(ch)

	for i := 0; i < cap(ch)+4; i++ {
		hub.Publish(CalibrationAction, CalibrationActionEvent{Action: "Tick", Ts: int64(i)})
	}
	if got := len(ch); got != cap(ch) {
		t.Fatalf("slow subscriber queue length = %d, want capacity %d without blocking", got, cap(ch))
	}
}
