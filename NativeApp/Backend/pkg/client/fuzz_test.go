package client

import (
	"encoding/json"
	"testing"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/powerinfo"
)

func FuzzResponseDecoding(f *testing.F) {
	for _, seed := range []string{"true", "false", "0", "1", "", "null", `{"State":1,"DesignCapacity":5000}`, `{"chargingControl":true}`} {
		f.Add(seed)
	}
	f.Fuzz(func(t *testing.T, input string) {
		if len(input) > 1024*1024 {
			t.Skip("response body limit")
		}
		parsed, err := parseBoolResponse(input)
		if err == nil && input != "true" && input != "false" {
			t.Fatalf("parseBoolResponse accepted %q as %v", input, parsed)
		}
		var battery powerinfo.Battery
		_ = json.Unmarshal([]byte(input), &battery)
		var capabilities compatibility.Capabilities
		_ = json.Unmarshal([]byte(input), &capabilities)
	})
}
