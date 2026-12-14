package daemon

import (
	"bufio"
	"errors"
	"io"
	"net"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestDaemonHTTPServerHasReadDeadlines(t *testing.T) {
	server := newDaemonHTTPServer(setupRoutes())
	if server.ReadHeaderTimeout != 2*time.Second || server.ReadTimeout != 5*time.Second || server.IdleTimeout != 30*time.Second {
		t.Fatalf("unexpected server timeouts: header=%s read=%s idle=%s", server.ReadHeaderTimeout, server.ReadTimeout, server.IdleTimeout)
	}
}

func TestDaemonHTTPServerTimesOutStalledRequestBody(t *testing.T) {
	previousRead, previousHeader := daemonReadTimeout, daemonReadHeaderTimeout
	daemonReadTimeout, daemonReadHeaderTimeout = 50*time.Millisecond, 50*time.Millisecond
	t.Cleanup(func() { daemonReadTimeout, daemonReadHeaderTimeout = previousRead, previousHeader })

	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	server := newDaemonHTTPServer(setupRoutes())
	done := make(chan struct{})
	go func() {
		_ = server.Serve(listener)
		close(done)
	}()
	t.Cleanup(func() {
		_ = server.Close()
		<-done
	})

	conn, err := net.Dial("tcp", listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	if _, err = conn.Write([]byte("PUT /garden HTTP/1.1\r\nHost: unix\r\nContent-Type: application/json\r\nContent-Length: 1024\r\n\r\n")); err != nil {
		t.Fatal(err)
	}
	_ = conn.SetReadDeadline(time.Now().Add(750 * time.Millisecond))
	reader := bufio.NewReader(conn)
	status, err := reader.ReadString('\n')
	if err == nil && strings.Contains(status, "400") {
		return
	}
	if err == nil {
		t.Fatalf("stalled body produced unexpected status line %q", status)
	}
	if errors.Is(err, io.EOF) {
		return
	}
	var netErr net.Error
	if errors.As(err, &netErr) && netErr.Timeout() {
		t.Fatal("server left stalled request body untreated until the client-side deadline")
	}
	if status == "" {
		t.Fatalf("unexpected response read error: %v", err)
	}
	if !strings.Contains(status, http.StatusText(http.StatusBadRequest)) && !strings.Contains(status, "400") {
		t.Fatalf("unexpected status line %q (read error %v)", status, err)
	}
}
