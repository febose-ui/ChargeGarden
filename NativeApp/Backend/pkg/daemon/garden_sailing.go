package daemon

type sailingSession struct {
	active, plugged bool
	lower, upper    int
}

var gardenSailing sailingSession

// Sailing starts a charging session only at the lower boundary, continues that
// session to the target, and starts reconnected mid-range batteries paused.
func (s *sailingSession) hold(charge, lower, upper int, plugged bool) bool {
	if lower < 20 {
		lower = 20
	}
	if !plugged {
		s.active = false
		s.plugged = false
		s.lower = lower
		s.upper = upper
		return false
	}
	if !s.plugged || lower != s.lower || upper != s.upper {
		s.active = false
	}
	s.plugged = true
	s.lower = lower
	s.upper = upper
	if charge <= lower && charge < upper {
		s.active = true
	}
	if charge >= upper {
		s.active = false
	}
	return lower < upper && charge >= lower && charge < upper && !s.active
}
