package daemon

import (
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/apierror"
)

// The small shared handler pattern every endpoint uses: decode-or-400,
// validate-or-400 and save-or-500. Responses carry a machine-readable code in
// the error envelope; the diagnostic detail stays available to the CLI/logs but
// is never the API's user-facing contract.

// bindJSON decodes the request body into v. On failure it writes the 400
// response exactly like the previous open-coded handlers and returns false.
func bindJSON(c *gin.Context, v any) bool {
	if err := c.BindJSON(v); err != nil {
		writeAPIError(c, http.StatusBadRequest, apierror.CodeInvalidJSON, err)
		return false
	}
	return true
}

// shouldBindJSON is bindJSON for the ShouldBindJSON call sites.
func shouldBindJSON(c *gin.Context, v any) bool {
	if err := c.ShouldBindJSON(v); err != nil {
		writeAPIError(c, http.StatusBadRequest, apierror.CodeInvalidJSON, err)
		return false
	}
	return true
}

// writeAPIError writes a typed error envelope and aborts the context with the
// same typed error attached, preserving the response sequence the handlers used inline.
func writeAPIError(c *gin.Context, status int, code apierror.Code, err error) {
	typed := apierror.New(code, err)
	c.IndentedJSON(status, gin.H{"error": typed})
	_ = c.AbortWithError(status, typed)
}

// writeOperationError preserves a typed code already produced inside the
// operation (for example config-save versus cron-validation failures) and
// otherwise uses the endpoint's operation-specific fallback.
func writeOperationError(c *gin.Context, status int, fallback apierror.Code, err error) {
	code := fallback
	var typed *apierror.Error
	if errors.As(err, &typed) && typed.Code != "" {
		code = typed.Code
	}
	writeAPIError(c, status, code, err)
}

// abortWithStatus writes err as a typed response body and aborts the context.
func abortWithStatus(c *gin.Context, status int, code apierror.Code, err error) {
	writeAPIError(c, status, code, err)
}

// badRequest reports a validation failure at 400.
func badRequest(c *gin.Context, code apierror.Code, err error) {
	abortWithStatus(c, http.StatusBadRequest, code, err)
}

// saveConfig persists the config or writes the 500 response and returns false.
func saveConfig(c *gin.Context) bool {
	if err := conf.Save(); err != nil {
		logrus.Errorf("saveConfig failed: %v", err)
		abortWithStatus(c, http.StatusInternalServerError, apierror.CodeConfigSaveFailed, err)
		return false
	}
	return true
}
