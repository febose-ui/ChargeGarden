package client

import (
	"encoding/json"
	"strconv"
	"time"

	pkgerrors "github.com/pkg/errors"
)

func (c *Client) StartCalibration() (string, error) {
	return c.Send("POST", "/calibration/start", "")
}

func (c *Client) PauseCalibration() (string, error) { return c.Send("POST", "/calibration/pause", "") }
func (c *Client) ResumeCalibration() (string, error) {
	return c.Send("POST", "/calibration/resume", "")
}
func (c *Client) CancelCalibration() (string, error) {
	return c.Send("POST", "/calibration/cancel", "")
}

type scheduleResponse struct {
	OK       bool        `json:"ok"`
	NextRuns []time.Time `json:"next_runs"`
}

func (c *Client) Schedule(cronExpr string) ([]time.Time, error) {
	body, err := c.Put("/schedule", strconv.Quote(cronExpr))
	if err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to set cron expression")
	}
	var resp scheduleResponse
	if err := json.Unmarshal([]byte(body), &resp); err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to read next runs")
	}
	return resp.NextRuns, nil
}

// ScheduleShow reads the current calibration schedule (cron expression and upcoming runs)
// without modifying anything. The show path must never go through the mutating PUT: an
// empty cron there means "disable".
func (c *Client) ScheduleShow() (string, []time.Time, error) {
	body, err := c.Get("/schedule")
	if err != nil {
		return "", nil, pkgerrors.Wrapf(err, "failed to read schedule")
	}
	var resp struct {
		OK       bool        `json:"ok"`
		Cron     string      `json:"cron"`
		NextRuns []time.Time `json:"next_runs"`
	}
	if err := json.Unmarshal([]byte(body), &resp); err != nil {
		return "", nil, pkgerrors.Wrapf(err, "failed to read schedule response")
	}
	return resp.Cron, resp.NextRuns, nil
}

func (c *Client) PostponeSchedule(d time.Duration) (string, error) {
	return c.Put("/schedule/postpone", strconv.Quote(d.String()))
}

func (c *Client) SkipSchedule() (string, error) {
	return c.Put("/schedule/skip", "")
}

func (c *Client) SetCalibrationDischargeThreshold(threshold int) (string, error) {
	return c.Put("/calibration/discharge-threshold", strconv.Itoa(threshold))
}

func (c *Client) SetCalibrationHoldDurationMinutes(minutes int) (string, error) {
	return c.Put("/calibration/hold-duration", strconv.Itoa(minutes))
}
