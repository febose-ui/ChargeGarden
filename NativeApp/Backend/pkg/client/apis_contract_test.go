package client

import (
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/config"
)

type recordedRequest struct {
	method string
	path   string
	body   string
}

func contractClient(t *testing.T, responseBody string) (*Client, *[]recordedRequest) {
	t.Helper()
	requests := []recordedRequest{}
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		var body []byte
		if request.Body != nil {
			var err error
			body, err = io.ReadAll(request.Body)
			if err != nil {
				t.Fatal(err)
			}
		}
		requests = append(requests, recordedRequest{method: request.Method, path: request.URL.RequestURI(), body: string(body)})
		return &http.Response{
			StatusCode: http.StatusOK,
			Body:       io.NopCloser(strings.NewReader(responseBody)),
			Header:     make(http.Header),
		}, nil
	})}}
	return client, &requests
}

func requireSingleRequest(t *testing.T, requests []recordedRequest, method, path, body string) {
	t.Helper()
	if len(requests) != 1 {
		t.Fatalf("requests = %#v, want exactly one", requests)
	}
	got := requests[0]
	if got.method != method || got.path != path || got.body != body {
		t.Fatalf("request = %s %s body %q, want %s %s body %q", got.method, got.path, got.body, method, path, body)
	}
}

func TestPowerMutationAPIsUseDocumentedMethodsPathsAndPayloads(t *testing.T) {
	rows := []struct {
		name   string
		call   func(*Client) error
		method string
		path   string
		body   string
	}{
		{"set limit", func(c *Client) error { _, err := c.SetLimit(75); return err }, http.MethodPut, "/limit", "75"},
		{"disable for", func(c *Client) error { _, err := c.DisableFor(90 * time.Minute); return err }, http.MethodPut, "/disable", `"1h30m0s"`},
		{"set adapter", func(c *Client) error { _, err := c.SetAdapter(false); return err }, http.MethodPut, "/adapter", "false"},
		{"lower delta", func(c *Client) error { _, err := c.SetLowerLimitDelta(15); return err }, http.MethodPut, "/lower-limit-delta", "15"},
		{"idle sleep", func(c *Client) error { _, err := c.SetPreventIdleSleep(true); return err }, http.MethodPut, "/prevent-idle-sleep", "true"},
		{"pre sleep", func(c *Client) error { _, err := c.SetDisableChargingPreSleep(false); return err }, http.MethodPut, "/disable-charging-pre-sleep", "false"},
		{"system sleep", func(c *Client) error { _, err := c.SetPreventSystemSleep(true); return err }, http.MethodPut, "/prevent-system-sleep", "true"},
		{"magsafe", func(c *Client) error {
			_, err := c.SetControlMagSafeLED(config.ControlMagSafeModeAlwaysOff)
			return err
		}, http.MethodPut, "/magsafe-led", `"always-off"`},
	}
	for _, row := range rows {
		t.Run(row.name, func(t *testing.T) {
			client, requests := contractClient(t, `"ok"`)
			if err := row.call(client); err != nil {
				t.Fatal(err)
			}
			requireSingleRequest(t, *requests, row.method, row.path, row.body)
		})
	}
}

func TestCalibrationAndScheduleAPIsUseDocumentedMethodsPathsAndPayloads(t *testing.T) {
	rows := []struct {
		name   string
		call   func(*Client) error
		method string
		path   string
		body   string
	}{
		{"start", func(c *Client) error { _, err := c.StartCalibration(); return err }, http.MethodPost, "/calibration/start", ""},
		{"pause", func(c *Client) error { _, err := c.PauseCalibration(); return err }, http.MethodPost, "/calibration/pause", ""},
		{"resume", func(c *Client) error { _, err := c.ResumeCalibration(); return err }, http.MethodPost, "/calibration/resume", ""},
		{"cancel", func(c *Client) error { _, err := c.CancelCalibration(); return err }, http.MethodPost, "/calibration/cancel", ""},
		{"postpone", func(c *Client) error { _, err := c.PostponeSchedule(45 * time.Minute); return err }, http.MethodPut, "/schedule/postpone", `"45m0s"`},
		{"skip", func(c *Client) error { _, err := c.SkipSchedule(); return err }, http.MethodPut, "/schedule/skip", ""},
		{"threshold", func(c *Client) error { _, err := c.SetCalibrationDischargeThreshold(12); return err }, http.MethodPut, "/calibration/discharge-threshold", "12"},
		{"hold", func(c *Client) error { _, err := c.SetCalibrationHoldDurationMinutes(95); return err }, http.MethodPut, "/calibration/hold-duration", "95"},
	}
	for _, row := range rows {
		t.Run(row.name, func(t *testing.T) {
			client, requests := contractClient(t, `"ok"`)
			if err := row.call(client); err != nil {
				t.Fatal(err)
			}
			requireSingleRequest(t, *requests, row.method, row.path, row.body)
		})
	}
}

func TestBooleanAndNumericReadersValidateResponseShape(t *testing.T) {
	for _, row := range []struct {
		name string
		call func(*Client) (bool, error)
		path string
	}{
		{"adapter", (*Client).GetAdapter, "/adapter"},
		{"charging", (*Client).GetCharging, "/charging"},
		{"plugged", (*Client).GetPluggedIn, "/plugged-in"},
		{"capable", (*Client).GetChargingControlCapable, "/charging-control-capable"},
	} {
		t.Run(row.name+" true", func(t *testing.T) {
			client, requests := contractClient(t, "true")
			got, err := row.call(client)
			if err != nil || !got {
				t.Fatalf("call = %v, %v; want true", got, err)
			}
			requireSingleRequest(t, *requests, http.MethodGet, row.path, "")
		})
		t.Run(row.name+" malformed", func(t *testing.T) {
			client, _ := contractClient(t, "yes")
			if _, err := row.call(client); err == nil {
				t.Fatal("malformed boolean response accepted")
			}
		})
	}

	client, requests := contractClient(t, "73")
	charge, err := client.GetCurrentCharge()
	if err != nil || charge != 73 {
		t.Fatalf("GetCurrentCharge() = %d, %v; want 73", charge, err)
	}
	requireSingleRequest(t, *requests, http.MethodGet, "/current-charge", "")
	client, _ = contractClient(t, "73%")
	if _, err := client.GetCurrentCharge(); err == nil {
		t.Fatal("malformed charge response accepted")
	}
}

func TestStructuredReadersValidateJSONContracts(t *testing.T) {
	client, requests := contractClient(t, `{"State":1,"DesignCapacity":5000,"MaxCapacity":4300,"ChargeRate":-1200,"DesignVoltage":11.4}`)
	battery, err := client.GetBatteryInfo()
	if err != nil {
		t.Fatal(err)
	}
	if battery.State != 1 || battery.DesignCapacity != 5000 || battery.MaxCapacity != 4300 || battery.ChargeRate != -1200 || battery.DesignVoltage != 11.4 {
		t.Fatalf("GetBatteryInfo() = %+v", battery)
	}
	requireSingleRequest(t, *requests, http.MethodGet, "/battery-info", "")

	client, requests = contractClient(t, `{"limit":80,"lowerLimitDelta":5}`)
	conf, err := client.GetConfig()
	if err != nil {
		t.Fatal(err)
	}
	if conf == nil {
		t.Fatal("GetConfig() returned nil")
	}
	requireSingleRequest(t, *requests, http.MethodGet, "/config", "")

	client, requests = contractClient(t, `"1.2.3-chargegarden.4.5"`)
	version, err := client.GetVersion()
	if err != nil || version != "1.2.3-chargegarden.4.5" {
		t.Fatalf("GetVersion() = %q, %v", version, err)
	}
	requireSingleRequest(t, *requests, http.MethodGet, "/version", "")
	client, _ = contractClient(t, `not-json`)
	if _, err := client.GetVersion(); err == nil {
		t.Fatal("malformed version response accepted")
	}
}

func TestTelemetryReadersValidateQueryAndJSONContracts(t *testing.T) {
	for _, row := range []struct {
		power       bool
		calibration bool
		path        string
	}{
		{true, true, "/telemetry"},
		{false, true, "/telemetry?power=0"},
		{true, false, "/telemetry?calibration=0"},
		{false, false, "/telemetry?power=0&calibration=0"},
	} {
		client, requests := contractClient(t, `{"power":{"Calculations":{"SystemPower":12.5}},"calibration":{"phase":"Idle"}}`)
		telemetry, err := client.GetTelemetry(row.power, row.calibration)
		if err != nil {
			t.Fatal(err)
		}
		if telemetry.Power == nil || telemetry.Calibration == nil {
			t.Fatalf("GetTelemetry() = %+v", telemetry)
		}
		requireSingleRequest(t, *requests, http.MethodGet, row.path, "")
	}

	client, requests := contractClient(t, `{"Adapter":{"InputVoltage":20,"InputAmperage":1.5},"Battery":{"CycleCount":321},"Calculations":{"ACPower":30,"BatteryPower":-4,"SystemPower":26,"HealthByMaxCapacity":86}}`)
	power, err := client.GetPowerTelemetry()
	if err != nil {
		t.Fatal(err)
	}
	if power.Adapter.InputVoltage != 20 || power.Battery.CycleCount != 321 || power.Calculations.SystemPower != 26 || power.Calculations.HealthByMaxCapacity != 86 {
		t.Fatalf("GetPowerTelemetry() = %+v", power)
	}
	requireSingleRequest(t, *requests, http.MethodGet, "/power-telemetry", "")
	client, _ = contractClient(t, `not-json`)
	if _, err := client.GetPowerTelemetry(); err == nil {
		t.Fatal("malformed power telemetry accepted")
	}
}

func TestScheduleReadersAndMutationValidateResponses(t *testing.T) {
	next := time.Date(2026, time.December, 14, 9, 30, 0, 0, time.UTC)
	body := fmt.Sprintf(`{"ok":true,"cron":"30 9 * * 1","next_runs":[%q]}`, next.Format(time.RFC3339Nano))
	client, requests := contractClient(t, body)
	cron, runs, err := client.ScheduleShow()
	if err != nil || cron != "30 9 * * 1" || len(runs) != 1 || !runs[0].Equal(next) {
		t.Fatalf("ScheduleShow() = %q, %v, %v", cron, runs, err)
	}
	requireSingleRequest(t, *requests, http.MethodGet, "/schedule", "")

	body = fmt.Sprintf(`{"ok":true,"next_runs":[%q]}`, next.Format(time.RFC3339Nano))
	client, requests = contractClient(t, body)
	runs, err = client.Schedule("30 9 * * 1")
	if err != nil || len(runs) != 1 || !runs[0].Equal(next) {
		t.Fatalf("Schedule() = %v, %v", runs, err)
	}
	requireSingleRequest(t, *requests, http.MethodPut, "/schedule", `"30 9 * * 1"`)

	client, _ = contractClient(t, `not-json`)
	if _, _, err := client.ScheduleShow(); err == nil {
		t.Fatal("malformed schedule-show response accepted")
	}
	if _, err := client.Schedule("30 9 * * 1"); err == nil {
		t.Fatal("malformed schedule response accepted")
	}
}

func TestMalformedReaderResponsesAreErrorsNotZeroValues(t *testing.T) {
	for _, row := range []struct {
		name string
		body string
		call func(*Client) error
	}{
		{"current charge text", "soon", func(c *Client) error { _, err := c.GetCurrentCharge(); return err }},
		{"current charge object", `{"percent":70}`, func(c *Client) error { _, err := c.GetCurrentCharge(); return err }},
		{"battery malformed json", `{"State":`, func(c *Client) error { _, err := c.GetBatteryInfo(); return err }},
		{"battery wrong types", `{"State":"charging"}`, func(c *Client) error { _, err := c.GetBatteryInfo(); return err }},
		{"capability malformed json", `{"chargingControl":`, func(c *Client) error { _, err := c.GetCompatibility(); return err }},
		{"capability wrong type", `{"chargingControl":"yes"}`, func(c *Client) error { _, err := c.GetCompatibility(); return err }},
		{"config malformed json", `{"limit":`, func(c *Client) error { _, err := c.GetConfig(); return err }},
		{"version malformed json", `"unterminated`, func(c *Client) error { _, err := c.GetVersion(); return err }},
		{"power telemetry malformed json", `{"Calculations":`, func(c *Client) error { _, err := c.GetPowerTelemetry(); return err }},
		{"unified telemetry malformed json", `{"power":`, func(c *Client) error { _, err := c.GetTelemetry(true, true); return err }},
	} {
		t.Run(row.name, func(t *testing.T) {
			client, requests := contractClient(t, row.body)
			if err := row.call(client); err == nil {
				t.Fatalf("malformed response %q was accepted", row.body)
			}
			if len(*requests) != 1 {
				t.Fatalf("requests = %#v, want exactly one", *requests)
			}
		})
	}
}

func TestGetTelemetryQueryContract(t *testing.T) {
	for _, row := range []struct {
		name               string
		power, calibration bool
		wantQuery          string
	}{
		{"both included", true, true, ""},
		{"power excluded", false, true, "power=0"},
		{"calibration excluded", true, false, "calibration=0"},
		{"both excluded", false, false, "power=0&calibration=0"},
	} {
		t.Run(row.name, func(t *testing.T) {
			client, requests := contractClient(t, `{}`)
			if _, err := client.GetTelemetry(row.power, row.calibration); err != nil {
				t.Fatal(err)
			}
			requireSingleRequest(t, *requests, http.MethodGet, "/telemetry"+map[bool]string{true: "?" + row.wantQuery, false: ""}[row.wantQuery != ""], "")
		})
	}
}
