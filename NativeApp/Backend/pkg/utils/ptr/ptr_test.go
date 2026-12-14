package ptr

import "testing"

func TestAllPtrFieldsNil(t *testing.T) {
	type row struct {
		name  string
		value any
		want  bool
	}
	type example struct {
		A *int
		B *string
		C int
	}
	one := 1
	rows := []row{
		{"typed nil pointer", (*example)(nil), true},
		{"all nil", &example{}, true},
		{"non-pointer fields ignored", &example{C: 9}, true},
		{"one pointer present", &example{A: &one}, false},
	}
	for _, row := range rows {
		t.Run(row.name, func(t *testing.T) {
			if got := AllPtrFieldsNil(row.value); got != row.want {
				t.Fatalf("AllPtrFieldsNil() = %v, want %v", got, row.want)
			}
		})
	}
}

func TestAllPtrFieldsNilRejectsUntypedNil(t *testing.T) {
	defer func() {
		if recover() == nil {
			t.Fatal("AllPtrFieldsNil(nil) did not panic")
		}
	}()
	_ = AllPtrFieldsNil(nil)
}

func TestPointerHelpers(t *testing.T) {
	if got := To(42); got == nil || *got != 42 {
		t.Fatalf("To(42) = %v", got)
	}
	if got := Deref(To(7), 3); got != 7 {
		t.Fatalf("Deref(non-nil) = %d, want 7", got)
	}
	if got := Deref((*int)(nil), 3); got != 3 {
		t.Fatalf("Deref(nil) = %d, want 3", got)
	}
	if !Equal((*int)(nil), (*int)(nil)) {
		t.Fatal("Equal(nil, nil) = false")
	}
	if Equal(To(1), (*int)(nil)) || Equal((*int)(nil), To(1)) {
		t.Fatal("Equal treated nil as non-nil")
	}
	if !Equal(To(4), To(4)) || Equal(To(4), To(5)) {
		t.Fatal("Equal compared pointer identity rather than values")
	}
}
