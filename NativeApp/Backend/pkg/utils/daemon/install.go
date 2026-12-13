package daemon

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/sirupsen/logrus"

	"github.com/charlie0129/batt/hack"
)

var (
	plistPath = "/Library/LaunchDaemons/cc.chlc.batt.plist"

	executablePath = os.Executable
	absolutePath   = filepath.Abs
	chmod          = os.Chmod
	mkdirAll       = os.MkdirAll
	statFile       = os.Stat
	writeFile      = os.WriteFile
	chown          = os.Chown
	runLaunchctl   = func(action, plist string) error {
		return exec.Command("/bin/launchctl", action, plist).Run()
	}
)

func Install() error {
	// Get the path to the current executable
	exePath, err := executablePath()
	if err != nil {
		return fmt.Errorf("failed to get the path to the current executable: %w", err)
	}
	exePath, err = absolutePath(exePath)
	if err != nil {
		return fmt.Errorf("failed to get the absolute path to the current executable: %w", err)
	}

	err = chmod(exePath, 0755)
	if err != nil {
		return fmt.Errorf("failed to chmod the current executable to 0755: %w", err)
	}

	logrus.Infof("current executable path: %s", exePath)

	tmpl := strings.ReplaceAll(hack.LaunchDaemonPlistTemplate, "/path/to/batt", exePath)

	logrus.Infof("writing launch daemon to /Library/LaunchDaemons")

	// mkdir -p
	err = mkdirAll(filepath.Dir(plistPath), 0755)
	if err != nil {
		return fmt.Errorf("failed to create /Library/LaunchDaemons: %w", err)
	}

	// warn if the file already exists
	_, err = statFile(plistPath)
	if err == nil {
		logrus.Errorf("%s already exists", plistPath)
	}

	err = writeFile(plistPath, []byte(tmpl), 0644)
	if err != nil {
		return fmt.Errorf("failed to write %s: %w", plistPath, err)
	}

	// chown root:wheel
	err = chown(plistPath, 0, 0)
	if err != nil {
		return fmt.Errorf("failed to chown %s: %w", plistPath, err)
	}

	logrus.Infof("starting batt")

	// run launchctl load /Library/LaunchDaemons/cc.chlc.batt.plist
	err = runLaunchctl("load", plistPath)
	if err != nil {
		return fmt.Errorf("failed to load %s: %w", plistPath, err)
	}

	return nil
}
