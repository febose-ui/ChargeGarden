package client

// TODO: make this package public, so other clients can call it

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/charlie0129/batt/pkg/apierror"
	"github.com/sirupsen/logrus"
)

// Client is a struct for communicating with batt daemon
type Client struct {
	socketPath string
	httpClient *http.Client
}

// DefaultRequestTimeout bounds ordinary daemon API calls. The Unix socket is
// local, so fifteen seconds already includes generous headroom for the slowest
// legitimate endpoint (the energy sampler's six-second powermetrics window).
// NewClientWithTimeout remains available for callers that explicitly need a
// different policy.
const DefaultRequestTimeout = 15 * time.Second

// maxResponseBodyBytes bounds memory consumed by one ordinary API response.
// Legitimate responses are small telemetry/config objects; even the energy
// process list is far below this limit.
const maxResponseBodyBytes = 4 * 1024 * 1024

// NewClient is a constructor for creating a new Client
func NewClient(socketPath string) *Client {
	return NewClientWithTimeout(socketPath, DefaultRequestTimeout)
}

// NewClientWithTimeout constructs a client with an optional whole-request
// timeout. A zero timeout preserves the default behavior.
func NewClientWithTimeout(socketPath string, timeout time.Duration) *Client {
	return &Client{
		socketPath: socketPath,
		httpClient: &http.Client{
			Timeout: timeout,
			Transport: &http.Transport{
				DialContext: func(_ context.Context, _, _ string) (net.Conn, error) {
					conn, err := net.Dial("unix", socketPath)
					if err != nil {
						if os.IsNotExist(err) || strings.Contains(err.Error(), "no such file or directory") {
							return nil, ErrDaemonNotRunning
						}
						if os.IsPermission(err) {
							return nil, ErrPermissionDenied
						}
						logrus.Errorf("failed to connect to unix socket: %v", err)
						return nil, err
					}
					return conn, err
				},
			},
		},
	}
}

// Send is a method for sending a request to the batt daemon
func (c *Client) Send(method string, path string, data string) (string, error) {
	logrus.WithFields(logrus.Fields{
		"method": method,
		"path":   path,
		"data":   data,
		"unix":   c.socketPath,
	}).Debug("sending request")

	var resp *http.Response
	var err error
	url := "http://unix" + path

	switch method {
	case "GET":
		resp, err = c.httpClient.Get(url)
	case "POST":
		resp, err = c.httpClient.Post(url, "application/octet-stream", strings.NewReader(data))
	case "PUT":
		req, err2 := http.NewRequest("PUT", url, strings.NewReader(data))
		if err2 != nil {
			return "", fmt.Errorf("failed to create request: %w", err2)
		}
		resp, err = c.httpClient.Do(req)
	default:
		return "", fmt.Errorf("unknown method: %s", method)
	}

	if err != nil {
		return "", fmt.Errorf("failed to send request: %w", err)
	}

	defer func() {
		if err := resp.Body.Close(); err != nil {
			logrus.Errorf("failed to close response body: %v", err)
		}
	}()

	b, err := io.ReadAll(io.LimitReader(resp.Body, maxResponseBodyBytes+1))
	if err != nil {
		return "", fmt.Errorf("failed to read response body: %w", err)
	}
	if len(b) > maxResponseBodyBytes {
		return "", apierror.NewDetail(apierror.CodeUnexpectedResponse, fmt.Sprintf("response body exceeds %d bytes", maxResponseBodyBytes))
	}
	body := string(b)

	// To handle the case where the daemon is so outdated that it doesn't know about a certain path.
	if resp.StatusCode == http.StatusNotFound {
		return "", ErrNotFound
	}

	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		if typed, ok := apierror.Decode(b); ok {
			return "", typed
		}
		return "", apierror.NewDetail(apierror.CodeUnexpectedResponse, fmt.Sprintf("status %d", resp.StatusCode))
	}

	return body, nil
}

// Get is a method for sending a GET request to the batt daemon
func (c *Client) Get(path string) (string, error) {
	return c.Send("GET", path, "")
}

// Put is a method for sending a PUT request to the batt daemon
func (c *Client) Put(path string, data string) (string, error) {
	return c.Send("PUT", path, data)
}
