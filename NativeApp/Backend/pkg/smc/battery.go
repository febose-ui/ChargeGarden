package smc

import (
	"fmt"
	"github.com/peterneutron/powerkit-go/pkg/powerkit"
)

// ChargeGarden uses the same percentage macOS displays for all policies.
func (c *AppleSMC) GetBatteryCharge() (int, error) {
	// Mock controllers must not read the host Mac: policy tests supply their own level.
	if c.mocked {
		value, err := c.Read(BatteryChargeKey)
		if err != nil {
			return 0, err
		}
		charge, err := value.Uint64()
		if err != nil {
			return 0, err
		}
		if charge > 100 {
			return 0, fmt.Errorf("invalid mock battery percentage %d", charge)
		}
		return int(charge), nil
	}
	info, err := powerkit.GetSystemInfo(powerkit.FetchOptions{QueryIOKit: true, QuerySMC: false})
	if err != nil {
		return 0, err
	}
	if info == nil || info.IOKit == nil {
		return 0, fmt.Errorf("macOS battery percentage unavailable")
	}
	charge := info.IOKit.Battery.CurrentCharge
	if charge < 0 || charge > 100 {
		return 0, fmt.Errorf("invalid battery percentage %d", charge)
	}
	return charge, nil
}
