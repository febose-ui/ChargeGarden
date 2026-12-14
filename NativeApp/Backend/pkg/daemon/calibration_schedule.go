// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"fmt"
	"time"

	"github.com/charlie0129/batt/pkg/apierror"
	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/events"
	"github.com/robfig/cron/v3"
	"github.com/sirupsen/logrus"
)

// upcomingRuns lists the next n occurrences of sched strictly after now, in order.
func upcomingRuns(sched cron.Schedule, now time.Time, n int) []time.Time {
	runs := make([]time.Time, 0, n)
	for range n {
		next := sched.Next(now)
		if next.IsZero() {
			break
		}
		runs = append(runs, next)
		now = next
	}
	return runs
}

// schedule sets the cron expression for scheduled calibrations and returns the next run times.
func schedule(cronExpr string) ([]time.Time, error) {
	if cronExpr == "" {
		prevCron := conf.Cron()
		if prevCron == "" {
			// Already disabled
			return nil, nil
		}

		conf.SetCron("")
		if err := conf.Save(); err != nil {
			logrus.WithError(err).Error("failed to save config")
			return nil, apierror.New(apierror.CodeConfigSaveFailed, err)
		}
		scheduler.Stop()
		if sseHub != nil {
			sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
				Action:  string(calibration.ActionScheduleDisable),
				Message: "Calibration schedule disabled",
				Ts:      time.Now().Unix(),
			})
		}
		return nil, nil
	}

	// Validate cron expression
	parser := cron.NewParser(cron.SecondOptional | cron.Minute | cron.Hour | cron.Dom | cron.Month | cron.Dow | cron.Descriptor)
	sched, err := parser.Parse(cronExpr)
	if err != nil {
		return nil, apierror.New(apierror.CodeInvalidCronExpression, err)
	}
	nextRuns := upcomingRuns(sched, time.Now(), 3)
	if len(nextRuns) == 0 {
		return nil, apierror.NewDetail(apierror.CodeInvalidCronExpression, "cron expression has no upcoming occurrence")
	}

	conf.SetCron(cronExpr)
	if err := conf.Save(); err != nil {
		logrus.WithError(err).Error("failed to save config")
		return nil, apierror.New(apierror.CodeConfigSaveFailed, err)
	}

	if err := scheduler.Schedule(cronExpr); err != nil {
		logrus.WithError(err).Error("failed to schedule calibration")
		return nil, apierror.New(apierror.CodeInvalidCronExpression, err)
	}
	scheduler.Start()

	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionSchedule),
			Message: fmt.Sprintf("Calibration scheduled at %s", nextRuns[0].Format("Jan _2 15:04")), // TODO: use cron descriptor
			Ts:      time.Now().Unix(),
		})
	}

	return nextRuns, nil
}

func postpone(duration time.Duration) error {
	if err := scheduler.Postpone(duration); err != nil {
		logrus.WithError(err).Error("failed to postpone calibration")
		return err
	}

	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionSchedulePostpone),
			Message: fmt.Sprintf("Calibration postponed for %s", duration.String()),
			Ts:      time.Now().Unix(),
		})
	}
	return nil
}

func skipNextSchedule() error {
	if err := scheduler.Skip(); err != nil {
		logrus.WithError(err).Error("failed to skip next scheduled calibration")
		return err
	}

	if sseHub != nil {
		sseHub.Publish(events.CalibrationAction, events.CalibrationActionEvent{
			Action:  string(calibration.ActionScheduleSkip),
			Message: "Calibration skipped",
			Ts:      time.Now().Unix(),
		})
	}
	return nil
}
