package daemon

import "testing"

// FuzzParseEnergyProcesses covers the hand-written plist walker behind the energy
// sampler. powermetrics output is external text: a malformed, truncated or
// future-format sample must return an error, never panic the daemon.
func FuzzParseEnergyProcesses(f *testing.F) {
	f.Add([]byte(`<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>processes</key><array><dict><key>pid</key><integer>42</integer><key>name</key><string>app</string><key>energy_impact_per_s</key><real>1.5</real></dict></array></dict></plist>`))
	f.Add([]byte(`<plist><array><dict><key>pid</key><integer>1</integer><key>energy_impact</key><real>0.25</real></dict></array></plist>` + "\x00" + `<plist><dict/></plist>`))
	f.Add([]byte(`<plist><dict><key>pid</key><string>not a number</string></dict></plist>`))
	f.Add([]byte(`<plist><array><array><integer>1</integer></array></array></plist>`))
	f.Add([]byte(`not xml at all`))
	f.Add([]byte(``))
	f.Fuzz(func(t *testing.T, data []byte) {
		processes, err := parseEnergyProcesses(data)
		if err != nil {
			return
		}
		for _, process := range processes {
			if process.PID <= 0 {
				t.Fatalf("accepted a non-positive pid %d", process.PID)
			}
			if process.Impact != process.Impact {
				t.Fatalf("accepted a NaN energy impact for pid %d", process.PID)
			}
		}
	})
}
