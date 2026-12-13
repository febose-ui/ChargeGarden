package daemon

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

type launchctlCall struct {
	action string
	plist  string
}

func installFakeFilesystem(t *testing.T) (string, *[]launchctlCall) {
	t.Helper()
	oldPlist, oldExecutable, oldAbs := plistPath, executablePath, absolutePath
	oldChmod, oldMkdir, oldStat, oldWrite, oldChown, oldRun := chmod, mkdirAll, statFile, writeFile, chown, runLaunchctl
	t.Cleanup(func() {
		plistPath, executablePath, absolutePath = oldPlist, oldExecutable, oldAbs
		chmod, mkdirAll, statFile, writeFile, chown, runLaunchctl = oldChmod, oldMkdir, oldStat, oldWrite, oldChown, oldRun
	})
	root := t.TempDir()
	exe := filepath.Join(root, "batt")
	if err := os.WriteFile(exe, []byte("binary"), 0o700); err != nil {
		t.Fatal(err)
	}
	plistPath = filepath.Join(root, "Library", "LaunchDaemons", "cc.chlc.batt.plist")
	executablePath = func() (string, error) { return exe, nil }
	absolutePath = filepath.Abs
	chmod = os.Chmod
	mkdirAll = os.MkdirAll
	statFile = os.Stat
	writeFile = os.WriteFile
	chown = func(string, int, int) error { return nil }
	calls := []launchctlCall{}
	runLaunchctl = func(action, plist string) error {
		calls = append(calls, launchctlCall{action: action, plist: plist})
		return nil
	}
	return exe, &calls
}

func TestInstallWritesLaunchDaemonAndLoadsIt(t *testing.T) {
	exe, calls := installFakeFilesystem(t)
	if err := Install(); err != nil {
		t.Fatal(err)
	}
	body, err := os.ReadFile(plistPath)
	if err != nil {
		t.Fatal(err)
	}
	text := string(body)
	if !strings.Contains(text, exe) || strings.Contains(text, "/path/to/batt") {
		t.Fatalf("plist did not embed executable path:\n%s", text)
	}
	info, err := os.Stat(plistPath)
	if err != nil {
		t.Fatal(err)
	}
	if got := info.Mode().Perm(); got != 0o644 {
		t.Fatalf("plist mode = %o, want 644", got)
	}
	if len(*calls) != 1 || (*calls)[0] != (launchctlCall{action: "load", plist: plistPath}) {
		t.Fatalf("launchctl calls = %#v", *calls)
	}
	exeInfo, err := os.Stat(exe)
	if err != nil {
		t.Fatal(err)
	}
	if got := exeInfo.Mode().Perm(); got != 0o755 {
		t.Fatalf("executable mode = %o, want 755", got)
	}
}

func TestInstallPropagatesFilesystemAndLaunchctlFailures(t *testing.T) {
	for _, row := range []struct {
		name      string
		breakSeam func()
		want      string
	}{
		{"chmod", func() { chmod = func(string, os.FileMode) error { return errors.New("chmod failed") } }, "chmod the current executable"},
		{"mkdir", func() { mkdirAll = func(string, os.FileMode) error { return errors.New("mkdir failed") } }, "create /Library/LaunchDaemons"},
		{"write", func() { writeFile = func(string, []byte, os.FileMode) error { return errors.New("write failed") } }, "failed to write"},
		{"chown", func() { chown = func(string, int, int) error { return errors.New("chown failed") } }, "failed to chown"},
		{"launchctl", func() { runLaunchctl = func(string, string) error { return errors.New("load failed") } }, "failed to load"},
	} {
		t.Run(row.name, func(t *testing.T) {
			_, _ = installFakeFilesystem(t)
			row.breakSeam()
			err := Install()
			if err == nil || !strings.Contains(err.Error(), row.want) {
				t.Fatalf("Install error = %v, want substring %q", err, row.want)
			}
		})
	}
}

func TestUninstallUnloadsAndRemovesOnlyAfterSuccess(t *testing.T) {
	_, calls := installFakeFilesystem(t)
	if err := os.MkdirAll(filepath.Dir(plistPath), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(plistPath, []byte("plist"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := Uninstall(); err != nil {
		t.Fatal(err)
	}
	if len(*calls) != 1 || (*calls)[0] != (launchctlCall{action: "unload", plist: plistPath}) {
		t.Fatalf("launchctl calls = %#v", *calls)
	}
	if _, err := os.Stat(plistPath); !os.IsNotExist(err) {
		t.Fatalf("plist still exists or unexpected stat error: %v", err)
	}
}

func TestUninstallFailureLeavesPlistAndAbsentPlistIsClean(t *testing.T) {
	_, calls := installFakeFilesystem(t)
	runLaunchctl = func(action, plist string) error {
		*calls = append(*calls, launchctlCall{action: action, plist: plist})
		return errors.New("unload failed")
	}
	if err := os.MkdirAll(filepath.Dir(plistPath), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(plistPath, []byte("plist"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := Uninstall(); err == nil || !strings.Contains(err.Error(), "unload failed") {
		t.Fatalf("Uninstall error = %v, want unload failure", err)
	}
	if _, err := os.Stat(plistPath); err != nil {
		t.Fatalf("failed unload must leave plist for inspection: %v", err)
	}
	if len(*calls) != 1 {
		t.Fatalf("launchctl calls = %#v", *calls)
	}

	_, calls = installFakeFilesystem(t)
	if err := Uninstall(); err != nil {
		t.Fatalf("absent plist after successful unload should be clean: %v", err)
	}
	if len(*calls) != 1 || (*calls)[0].action != "unload" {
		t.Fatalf("launchctl calls = %#v", *calls)
	}
}
