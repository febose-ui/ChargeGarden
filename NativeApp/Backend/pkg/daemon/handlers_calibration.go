package daemon

import (
	"fmt"
	"github.com/charlie0129/batt/pkg/apierror"
	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/gin-gonic/gin"
	"github.com/robfig/cron/v3"
	"github.com/sirupsen/logrus"
	"net/http"
	"time"
)

func postStartCalibration(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	// Read threshold & hold from current config getters
	threshold := conf.CalibrationDischargeThreshold()
	hold := conf.CalibrationHoldDurationMinutes()
	if err := startCalibration(threshold, hold); err != nil {
		writeOperationError(c, http.StatusBadRequest, apierror.CodeCalibrationStartFailed, err)
		return
	}
	c.IndentedJSON(http.StatusCreated, gin.H{"ok": true})
}

func postPauseCalibration(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	if err := pauseCalibration(); err != nil {
		writeOperationError(c, http.StatusBadRequest, apierror.CodeCalibrationPauseFailed, err)
		return
	}
	c.IndentedJSON(http.StatusOK, gin.H{"ok": true})
}

func postResumeCalibration(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	if err := resumeCalibration(); err != nil {
		writeOperationError(c, http.StatusBadRequest, apierror.CodeCalibrationResumeFailed, err)
		return
	}
	c.IndentedJSON(http.StatusOK, gin.H{"ok": true})
}

func postCancelCalibration(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	if err := cancelCalibration(); err != nil {
		writeOperationError(c, http.StatusBadRequest, apierror.CodeCalibrationCancelFailed, err)
		return
	}
	c.IndentedJSON(http.StatusOK, gin.H{"ok": true})
}

func setSchedule(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	var cronExpr string
	if !bindJSON(c, &cronExpr) {
		return
	}

	nextRuns, err := schedule(cronExpr)
	if err != nil {
		writeOperationError(c, http.StatusBadRequest, apierror.CodeInvalidCronExpression, err)
		return
	}

	resp := gin.H{"ok": true}
	if nextRuns != nil {
		resp["next_runs"] = nextRuns
	}

	c.IndentedJSON(http.StatusCreated, resp)
}

// showSchedule is the read-only counterpart of setSchedule: it reports the saved cron
// expression and its upcoming runs without touching the config or the scheduler. The CLI's
// `schedule show` used to reuse the mutating PUT path, whose empty cron means "disable" — so
// merely checking your schedule silently deleted it.
func showSchedule(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	cronExpr := conf.Cron()
	if cronExpr == "" {
		c.IndentedJSON(http.StatusOK, gin.H{"ok": true, "cron": "", "next_runs": nil})
		return
	}
	sched, err := cron.NewParser(cron.SecondOptional | cron.Minute | cron.Hour | cron.Dom | cron.Month | cron.Dow | cron.Descriptor).Parse(cronExpr)
	if err != nil {
		// Only reachable if /etc/batt.json was hand-edited to an invalid expression.
		writeAPIError(c, http.StatusInternalServerError, apierror.CodeStoredCronInvalid, err)
		return
	}
	c.IndentedJSON(http.StatusOK, gin.H{"ok": true, "cron": cronExpr, "next_runs": upcomingRuns(sched, time.Now(), 3)})
}

func skipSchedule(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	if err := skipNextSchedule(); err != nil {
		writeOperationError(c, http.StatusBadRequest, apierror.CodeScheduleSkipFailed, err)
		return
	}

	c.IndentedJSON(http.StatusOK, gin.H{"ok": true})
}

func postponeSchedule(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	var raw string
	if !shouldBindJSON(c, &raw) {
		return
	}

	// default 1 hour
	if raw == "" {
		raw = "1h"
	}

	d, err := time.ParseDuration(raw)
	if err != nil {
		writeOperationError(c, http.StatusBadRequest, apierror.CodeInvalidDuration, err)
		return
	}
	if d <= 0 {
		writeOperationError(c, http.StatusBadRequest, apierror.CodeInvalidDuration, fmt.Errorf("duration must be positive, got %s", d))
		return
	}

	if err := postpone(d); err != nil {
		writeOperationError(c, http.StatusBadRequest, apierror.CodeSchedulePostponeFailed, err)
		return
	}

	c.IndentedJSON(http.StatusOK, gin.H{"ok": true})
}

func setCalibrationDischargeThreshold(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	var threshold int
	if !bindJSON(c, &threshold) {
		return
	}

	if threshold < 10 || threshold > 50 {
		err := fmt.Errorf("calibration discharge threshold must be between 10 and 50, got %d", threshold)
		badRequest(c, apierror.CodeInvalidCalibrationThreshold, err)
		return
	}

	conf.SetCalibrationDischargeThreshold(threshold)
	if !saveConfig(c) {
		return
	}

	logrus.Infof("set calibration discharge threshold to %d", threshold)

	// Check if calibration is running
	st := getCalibrationStatus()
	msg := fmt.Sprintf("Calibration discharge threshold set to %d%%", threshold)
	if st.Phase != calibration.PhaseIdle && st.Phase != calibration.PhaseRestore && st.Phase != calibration.PhaseError {
		msg += ". Note: A calibration is currently in progress. The new threshold will take effect on the next calibration."
	}

	c.IndentedJSON(http.StatusCreated, msg)
}

func setCalibrationHoldDurationMinutes(c *gin.Context) {
	if !requireCapability(c, compatibility.FeatureCalibration) {
		return
	}
	var minutes int
	if !bindJSON(c, &minutes) {
		return
	}

	if minutes < 10 || minutes > 24*60 {
		err := fmt.Errorf("calibration hold duration must be between 10 and 1440 minutes (24 hours), got %d", minutes)
		badRequest(c, apierror.CodeInvalidCalibrationHoldDuration, err)
		return
	}

	conf.SetCalibrationHoldDurationMinutes(minutes)
	if !saveConfig(c) {
		return
	}

	logrus.Infof("set calibration hold duration to %d minutes", minutes)

	// Check if calibration is running
	st := getCalibrationStatus()
	msg := fmt.Sprintf("Calibration hold duration set to %d minutes", minutes)
	if st.Phase != calibration.PhaseIdle && st.Phase != calibration.PhaseRestore && st.Phase != calibration.PhaseError {
		msg += ". Note: A calibration is currently in progress. The new hold duration will take effect on the next calibration."
	}

	c.IndentedJSON(http.StatusCreated, msg)
}
