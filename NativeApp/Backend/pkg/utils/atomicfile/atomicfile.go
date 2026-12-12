// Package atomicfile writes small state files atomically and durably.
package atomicfile

import (
	"os"
	"path/filepath"

	pkgerrors "github.com/pkg/errors"
)

// WriteFile writes data to a unique temporary file in the destination
// directory, fsyncs it, atomically renames it over path, and fsyncs the
// containing directory. A unique temporary name avoids the fixed-name
// collision where two concurrent writers can rename each other's temporary
// file away.
func WriteFile(path string, data []byte, perm os.FileMode) error {
	dir := filepath.Dir(path)
	tmp, err := os.CreateTemp(dir, "."+filepath.Base(path)+"-*.tmp")
	if err != nil {
		return pkgerrors.Wrapf(err, "create temporary file for %s", path)
	}
	tmpName := tmp.Name()
	committed := false
	defer func() {
		if !committed {
			_ = os.Remove(tmpName)
		}
	}()
	if err := tmp.Chmod(perm); err != nil {
		_ = tmp.Close()
		return pkgerrors.Wrap(err, "set temporary file permissions")
	}
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return pkgerrors.Wrap(err, "write temporary file")
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return pkgerrors.Wrap(err, "flush temporary file")
	}
	if err := tmp.Close(); err != nil {
		return pkgerrors.Wrap(err, "close temporary file")
	}
	if err := os.Rename(tmpName, path); err != nil {
		return pkgerrors.Wrapf(err, "replace %s", path)
	}
	committed = true

	dirFile, err := os.Open(dir)
	if err != nil {
		return pkgerrors.Wrap(err, "open state directory for flush")
	}
	syncErr := dirFile.Sync()
	closeErr := dirFile.Close()
	if syncErr != nil {
		return pkgerrors.Wrap(syncErr, "flush state directory")
	}
	if closeErr != nil {
		return pkgerrors.Wrap(closeErr, "close state directory")
	}
	return nil
}
