package daemon

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/pkg/apierror"
)

// The small shared handler pattern every endpoint uses: decode-or-400,
// validate-or-400 and save-or-500. Responses carry a machine-readable code in
// the error envelope; the diagnostic detail stays available to the CLI/logs but
// is never the API's user-facing contract.

// maxRequestBodyBytes is deliberately far larger than any legitimate daemon
// request (all current payloads are a scalar, small cron string, or small
// settings object) while bounding the memory a local client can make the
// daemon allocate before validation.
const maxRequestBodyBytes = 64 * 1024

// readJSONBody reads one bounded request body. Reading max+1 bytes lets the
// decoder reject an oversized body without first allocating the attacker's
// full input.
func readJSONBody(c *gin.Context) ([]byte, error) {
	if c.Request == nil || c.Request.Body == nil {
		return nil, errors.New("request body is empty")
	}
	body, err := io.ReadAll(io.LimitReader(c.Request.Body, maxRequestBodyBytes+1))
	if err != nil {
		return nil, err
	}
	if len(body) > maxRequestBodyBytes {
		return nil, fmt.Errorf("request body exceeds %d bytes", maxRequestBodyBytes)
	}
	return body, nil
}

// decodeJSONDocument decodes exactly one JSON value. It rejects trailing
// whitespace-free junk, a second JSON document, null scalars, and unknown
// object fields. Gin's binding helpers intentionally accept several of those
// shapes, which made misspelled settings silently no-op.
func decodeJSONDocument(data []byte, v any) error {
	trimmed := bytes.TrimSpace(data)
	if len(trimmed) == 0 {
		return errors.New("request body is empty")
	}
	if bytes.Equal(trimmed, []byte("null")) {
		return errors.New("request body must not be null")
	}
	decoder := json.NewDecoder(bytes.NewReader(trimmed))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(v); err != nil {
		return err
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		if err == nil {
			return errors.New("request body contains more than one JSON value")
		}
		return err
	}
	return nil
}

func decodeRequestJSON(c *gin.Context, v any) bool {
	body, err := readJSONBody(c)
	if err == nil {
		err = decodeJSONDocument(body, v)
	}
	if err != nil {
		writeAPIError(c, http.StatusBadRequest, apierror.CodeInvalidJSON, err)
		return false
	}
	return true
}

// bindJSON decodes the request body into v. On failure it writes the 400
// response exactly like the previous open-coded handlers and returns false.
func bindJSON(c *gin.Context, v any) bool {
	return decodeRequestJSON(c, v)
}

// shouldBindJSON is bindJSON for the former ShouldBindJSON call sites.
func shouldBindJSON(c *gin.Context, v any) bool {
	return decodeRequestJSON(c, v)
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
