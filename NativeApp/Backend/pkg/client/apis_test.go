package client

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/apierror"
	"github.com/charlie0129/batt/pkg/compatibility"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(request *http.Request) (*http.Response, error) {
	return f(request)
}

func TestDisableAdapterFor(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		if request.Method != http.MethodPut {
			t.Fatalf("method = %q, want PUT", request.Method)
		}
		if request.URL.Path != "/adapter/disable" {
			t.Fatalf("path = %q, want /adapter/disable", request.URL.Path)
		}
		body, err := io.ReadAll(request.Body)
		if err != nil {
			t.Fatal(err)
		}
		if got := string(body); got != `"2h0m0s"` {
			t.Fatalf("body = %q, want quoted duration", got)
		}
		return &http.Response{
			StatusCode: http.StatusCreated,
			Body:       io.NopCloser(strings.NewReader(`"ok"`)),
			Header:     make(http.Header),
		}, nil
	})}}

	if _, err := client.DisableAdapterFor(2 * time.Hour); err != nil {
		t.Fatal(err)
	}
}

func TestGetCompatibility(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		if request.URL.Path != "/compatibility" {
			t.Fatalf("path = %q", request.URL.Path)
		}
		return &http.Response{
			StatusCode: http.StatusOK,
			Body: io.NopCloser(strings.NewReader(`{
                "chargingControl": true,
                "chargeControlMode": "firmware",
                "sleepHooks": false,
                "magSafeLED": false,
                "adapterControl": false,
                "calibration": false
            }`)),
			Header: make(http.Header),
		}, nil
	})}}

	got, err := client.GetCompatibility()
	if err != nil {
		t.Fatal(err)
	}
	if !got.ChargingControl || got.ChargeControlMode != compatibility.ChargeControlFirmware || got.SleepHooks || got.MagSafeLED || got.AdapterControl || got.Calibration {
		t.Fatalf("unexpected compatibility: %+v", got)
	}
}

func TestSendDecodesTypedDaemonError(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(_ *http.Request) (*http.Response, error) {
		return &http.Response{
			StatusCode: http.StatusConflict,
			Body:       io.NopCloser(strings.NewReader(`{"error":{"code":"adapter_control_unavailable","detail":"firmware does not expose adapter control"}}`)),
			Header:     make(http.Header),
		}, nil
	})}}

	_, err := client.GetAdapter()
	if err == nil {
		t.Fatal("expected typed daemon error")
	}
	var typed *apierror.Error
	if !errors.As(err, &typed) {
		t.Fatalf("error type = %T, want *apierror.Error (%v)", err, err)
	}
	if typed.Code != apierror.CodeAdapterControlUnavailable {
		t.Fatalf("code = %q, want %q", typed.Code, apierror.CodeAdapterControlUnavailable)
	}
}

func TestSendDoesNotExposeUntypedDaemonBody(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(_ *http.Request) (*http.Response, error) {
		return &http.Response{
			StatusCode: http.StatusInternalServerError,
			Body:       io.NopCloser(strings.NewReader(`not json and not user copy`)),
			Header:     make(http.Header),
		}, nil
	})}}

	_, err := client.GetCharging()
	if err == nil {
		t.Fatal("expected error")
	}
	if strings.Contains(err.Error(), "not json and not user copy") {
		t.Fatalf("untyped daemon body leaked into client error: %v", err)
	}
	if !strings.Contains(err.Error(), "unexpected_response") {
		t.Fatalf("unexpected-response code missing: %v", err)
	}
}

func TestSubscribeEventsStopsPromptlyWhenContextIsCancelled(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(_ *http.Request) (*http.Response, error) {
		return &http.Response{
			StatusCode: http.StatusOK,
			Body:       io.NopCloser(strings.NewReader("")),
			Header:     make(http.Header),
		}, nil
	})}}

	ctx, cancel := context.WithCancel(context.Background())
	events := client.SubscribeEvents(ctx)
	time.Sleep(50 * time.Millisecond)
	cancel()
	select {
	case _, open := <-events:
		if open {
			t.Fatal("event channel remained open after cancellation")
		}
	case <-time.After(time.Second):
		t.Fatal("event subscriber goroutine did not stop promptly after cancellation")
	}
}

func TestSendRejectsOversizedResponse(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(_ *http.Request) (*http.Response, error) {
		return &http.Response{
			StatusCode: http.StatusOK,
			Body:       io.NopCloser(strings.NewReader(strings.Repeat("x", 4*1024*1024+1))),
			Header:     make(http.Header),
		}, nil
	})}}

	_, err := client.Get("/anything")
	if err == nil || !strings.Contains(err.Error(), "unexpected_response") {
		t.Fatalf("oversized response error = %v, want typed unexpected_response", err)
	}
}

func TestSubscribeEventsParsesFramesAndStopsAfterCancellation(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(_ *http.Request) (*http.Response, error) {
		body := ": comment\nretry: 1000\nevent: calibration.phase\ndata: {\"from\":\"Idle\",\"to\":\"ChargeToFull\",\"message\":\"charging\",\"ts\":123}\n\nevent: calibration.action\ndata: {\"action\":\"Start\",\ndata: \"ts\":124}\n\n"
		return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(strings.NewReader(body)), Header: make(http.Header)}, nil
	})}}
	ctx, cancel := context.WithCancel(context.Background())
	events := client.SubscribeEvents(ctx)
	first := <-events
	if first.Name != "calibration.phase" || string(first.Data) != `{"from":"Idle","to":"ChargeToFull","message":"charging","ts":123}` {
		t.Fatalf("first event = %#v", first)
	}
	second := <-events
	if second.Name != "calibration.action" || string(second.Data) != "{\"action\":\"Start\",\n\"ts\":124}" {
		t.Fatalf("second multi-line event = %#v", second)
	}
	cancel()
	select {
	case _, open := <-events:
		if open {
			t.Fatal("event channel remained open")
		}
	case <-time.After(1500 * time.Millisecond):
		t.Fatal("event subscriber did not stop after cancellation")
	}
}
