// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"strings"

	"github.com/gin-gonic/gin"
)

// Power changes accept only fixed, validated pmset arguments.
func setGardenPower(c *gin.Context) {
	var r struct {
		Source  string `json:"source"`
		Mode    string `json:"mode"`
		Enabled bool   `json:"enabled"`
	}
	if err := c.ShouldBindJSON(&r); err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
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
		c.JSON(503, gin.H{"error": err.Error()})
		return
	}
	args, err := powerArguments(r.Source, r.Mode, strings.Contains(strings.ToLower(string(caps)), "highpowermode"))
	if err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	output, err := gardenPowerCommand(args...)
	if err != nil {
		c.JSON(500, gin.H{"error": string(output) + err.Error()})
		return
	}
	c.JSON(200, gin.H{"ok": true})
}
