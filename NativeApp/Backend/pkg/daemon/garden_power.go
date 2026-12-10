// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"fmt"
	"strings"

	"github.com/gin-gonic/gin"

	"github.com/charlie0129/batt/pkg/apierror"
)

// Power changes accept only fixed, validated pmset arguments.
func setGardenPower(c *gin.Context) {
	var r struct {
		Source  string `json:"source"`
		Mode    string `json:"mode"`
		Enabled bool   `json:"enabled"`
	}
	if err := c.ShouldBindJSON(&r); err != nil {
		writeAPIError(c, 400, apierror.CodeInvalidJSON, err)
		return
	}
	if r.Mode == "" {
		r.Mode = "automatic"
		if r.Enabled {
			r.Mode = "low"
		}
	}
	caps, err := gardenPowerCaps()
	if err != nil {
		writeAPIError(c, 503, apierror.CodePowerCapabilitiesUnavailable, err)
		return
	}
	args, err := powerArguments(r.Source, r.Mode, strings.Contains(strings.ToLower(string(caps)), "highpowermode"))
	if err != nil {
		writeOperationError(c, 400, apierror.CodeInvalidPowerMode, err)
		return
	}
	output, err := gardenPowerCommand(args...)
	if err != nil {
		writeAPIError(c, 500, apierror.CodePowerModeWriteFailed, fmt.Errorf("%s: %w", string(output), err))
		return
	}
	c.JSON(200, gin.H{"ok": true})
}
