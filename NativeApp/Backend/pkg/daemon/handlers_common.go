package daemon

import (
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/sirupsen/logrus"
)

// The small shared handler pattern every endpoint uses: decode-or-400,
// validate-or-400 and save-or-500, with the exact same response sequence the
// ad-hoc handlers wrote before (body first, then abort with the error attached).

// bindJSON decodes the request body into v. On failure it writes the 400
// response exactly like the previous open-coded handlers and returns false.
func bindJSON(c *gin.Context, v any) bool {
	if err := c.BindJSON(v); err != nil {
		c.IndentedJSON(http.StatusBadRequest, err.Error())
		_ = c.AbortWithError(http.StatusBadRequest, err)
		return false
	}
	return true
}

// shouldBindJSON is bindJSON for the ShouldBindJSON call sites.
func shouldBindJSON(c *gin.Context, v any) bool {
	if err := c.ShouldBindJSON(v); err != nil {
		c.IndentedJSON(http.StatusBadRequest, err.Error())
		_ = c.AbortWithError(http.StatusBadRequest, err)
		return false
	}
	return true
}

// abortWithStatus writes err as the response body and aborts the context with
// the error attached, the same two-step sequence the handlers used inline.
func abortWithStatus(c *gin.Context, status int, err error) {
	c.IndentedJSON(status, err.Error())
	_ = c.AbortWithError(status, err)
}

// badRequest reports a validation failure at 400.
func badRequest(c *gin.Context, err error) {
	abortWithStatus(c, http.StatusBadRequest, err)
}

// saveConfig persists the config or writes the 500 response and returns false.
func saveConfig(c *gin.Context) bool {
	if err := conf.Save(); err != nil {
		logrus.Errorf("saveConfig failed: %v", err)
		c.IndentedJSON(http.StatusInternalServerError, err.Error())
		_ = c.AbortWithError(http.StatusInternalServerError, err)
		return false
	}
	return true
}
