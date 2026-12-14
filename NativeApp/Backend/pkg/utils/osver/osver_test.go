package osver

import "testing"

func TestParse(t *testing.T) {
	for _, row := range []struct {
		input string
		want  Version
	}{
		{"15.2", Version{Major: 15, Minor: 2, Patch: 0}},
		{"26.1.3", Version{Major: 26, Minor: 1, Patch: 3}},
	} {
		got, err := Parse(row.input)
		if err != nil || got != row.want {
			t.Fatalf("Parse(%q) = %#v, %v; want %#v", row.input, got, err, row.want)
		}
	}
	for _, input := range []string{"", "15", "15.2.1.4", "x.2", "15.x", "15.2.x", "15.-1", "-1.2", "15..2"} {
		if got, err := Parse(input); err == nil {
			t.Fatalf("Parse(%q) = %#v, nil; want error", input, got)
		}
	}
}

func TestCompareAndPredicates(t *testing.T) {
	base := Version{Major: 15, Minor: 2, Patch: 3}
	for _, row := range []struct {
		other Version
		want  int
	}{
		{Version{Major: 14, Minor: 9, Patch: 9}, 1},
		{Version{Major: 16, Minor: 0, Patch: 0}, -1},
		{Version{Major: 15, Minor: 1, Patch: 9}, 1},
		{Version{Major: 15, Minor: 3, Patch: 0}, -1},
		{Version{Major: 15, Minor: 2, Patch: 2}, 1},
		{Version{Major: 15, Minor: 2, Patch: 4}, -1},
		{base, 0},
	} {
		if got := base.Compare(row.other); got != row.want {
			t.Fatalf("%v.Compare(%v) = %d, want %d", base, row.other, got, row.want)
		}
		if row.want == 0 && (!base.Equal(row.other) || !base.AtLeast(row.other) || base.LessThan(row.other) || base.GreaterThan(row.other)) {
			t.Fatalf("equality predicates wrong for %v", row.other)
		}
		if row.want < 0 && (!base.LessThan(row.other) || base.GreaterThan(row.other) || base.Equal(row.other)) {
			t.Fatalf("less-than predicates wrong for %v", row.other)
		}
		if row.want > 0 && (!base.GreaterThan(row.other) || !base.AtLeast(row.other) || base.LessThan(row.other) || base.Equal(row.other)) {
			t.Fatalf("greater-than predicates wrong for %v", row.other)
		}
	}
}

func TestGetAndIsAtLeastAreCoherent(t *testing.T) {
	got := Get()
	if got.Major <= 0 || got.Minor < 0 || got.Patch < 0 {
		t.Fatalf("Get() = %#v, want a nonnegative macOS version", got)
	}
	if got != Get() {
		t.Fatal("Get() did not return its cached value consistently")
	}
	if !IsAtLeast(got.Major, got.Minor, got.Patch) {
		t.Fatalf("IsAtLeast(%v) = false for the current version", got)
	}
	if IsAtLeast(got.Major+1, 0, 0) {
		t.Fatalf("IsAtLeast(next major) = true for current version %v", got)
	}
}
