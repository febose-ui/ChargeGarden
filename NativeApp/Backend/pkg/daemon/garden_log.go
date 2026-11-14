// ChargeGarden extensions to batt, distributed under batt's GPL-2.0 license.
package daemon

import (
	"os"
	"syscall"
	"time"
	"unsafe"

	"github.com/sirupsen/logrus"
	"golang.org/x/sys/unix"
)

// applyGardenLogLevel: the helper logs at info unless debug logging was turned
// on from the app (Settings → Help → Helper debug logging).
func applyGardenLogLevel(level string) {
	if level == "debug" {
		logrus.SetLevel(logrus.DebugLevel)
	} else {
		logrus.SetLevel(logrus.InfoLevel)
	}
}

// gardenLogMaxBytes is when the launchd log file (/tmp/batt.log) is rotated.
const gardenLogMaxBytes = 2 << 20

// rotateGardenLog moves a log file over the size limit to <path>.1 (keeping a
// single previous file) and points stdout/stderr at a fresh file. launchd
// opened the file for us, so its path is read back from the descriptor.
func rotateGardenLog(maxBytes int64) (bool, error) {
	return rotateLogFile(os.Stderr, maxBytes, []int{1, 2})
}

// rotateLogFile rotates the file open as log when it reaches maxBytes and
// points every descriptor in targets at the fresh file.
func rotateLogFile(log *os.File, maxBytes int64, targets []int) (bool, error) {
	info, err := log.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() < maxBytes {
		return false, err
	}
	path, err := descriptorPath(int(log.Fd()))
	if err != nil {
		return false, err
	}
	if err := os.Rename(path, path+".1"); err != nil {
		return false, err
	}
	fresh, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		return false, err
	}
	defer fresh.Close()
	for _, fd := range targets {
		if err := syscall.Dup2(int(fresh.Fd()), fd); err != nil {
			return false, err
		}
	}
	return true, nil
}

func descriptorPath(fd int) (string, error) {
	buf := make([]byte, unix.PathMax)
	if _, _, errno := unix.Syscall(unix.SYS_FCNTL, uintptr(fd), uintptr(unix.F_GETPATH), uintptr(unsafe.Pointer(&buf[0]))); errno != 0 {
		return "", errno
	}
	n := 0
	for n < len(buf) && buf[n] != 0 {
		n++
	}
	return string(buf[:n]), nil
}

func startGardenLogRotation() {
	go func() {
		for {
			if rotated, err := rotateGardenLog(gardenLogMaxBytes); err != nil {
				logrus.WithError(err).Debug("log rotation skipped")
			} else if rotated {
				logrus.Info("log file rotated")
			}
			time.Sleep(30 * time.Minute)
		}
	}()
}
