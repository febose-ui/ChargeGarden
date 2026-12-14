package main

import (
	"strings"
	"testing"
	"time"
)

func FuzzParseDurationAndIntArg(f *testing.F) {
	for _, seed := range []string{"30m", "1d", "2w", "0d", "-1d", "1.5h", "", "99999999999999999999d", "80"} {
		f.Add(seed)
	}
	f.Fuzz(func(t *testing.T, input string) {
		if len(input) > 4096 {
			t.Skip("unbounded CLI input")
		}
		duration, durationErr := parseDuration(input)
		if durationErr == nil {
			if duration < 0 || duration > 15250*7*24*time.Hour {
				t.Fatalf("parseDuration(%q) = %v outside documented bounds", input, duration)
			}
		}
		value, intErr := parseIntArg([]string{input}, "value")
		if intErr == nil && strings.TrimSpace(input) != input {
			t.Fatalf("parseIntArg accepted whitespace-padded %q as %d", input, value)
		}
	})
}
