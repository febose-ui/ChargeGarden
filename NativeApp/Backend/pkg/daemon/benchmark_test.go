package daemon

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/powerinfo"
	"github.com/charlie0129/batt/pkg/smc"
	"github.com/charlie0129/gosmc"
)

func benchmarkValue(b *testing.B, key string, dataType gosmc.DataType, data ...byte) gosmc.Value {
	b.Helper()
	value, err := gosmc.NewValue(key, dataType, data)
	if err != nil {
		b.Fatal(err)
	}
	return value
}

// BenchmarkMaintainLoopLegacy measures one complete safe maintain-loop pass against the SMC
// mock: charge policy, sailing state and LED decision included, but no real hardware write.
func BenchmarkMaintainLoopLegacy(b *testing.B) {
	mock := smc.NewMockValues(
		benchmarkValue(b, smc.ChargingKey1, gosmc.TypeUInt8, 0),
		benchmarkValue(b, smc.ChargingKey2, gosmc.TypeUInt8, 0),
		benchmarkValue(b, smc.BatteryChargeKey, gosmc.TypeUInt8, 76),
		benchmarkValue(b, smc.ACPowerKey, gosmc.TypeUInt8, 1),
	)
	if err := mock.Open(); err != nil {
		b.Fatal(err)
	}
	b.Cleanup(func() { _ = mock.Close() })

	previousSMC, previousConf, previousCapabilities := smcConn, conf, capabilities
	previousGarden, previousPath := garden, gardenPath
	previousRecorder := loopRecorder
	b.Cleanup(func() {
		smcConn, conf, capabilities = previousSMC, previousConf, previousCapabilities
		garden, gardenPath = previousGarden, previousPath
		loopRecorder = previousRecorder
	})
	smcConn = mock
	conf = &mockConf{upper: 80, lower: 75}
	capabilities = compatibility.Capabilities{ChargingControl: true, ChargeControlMode: compatibility.ChargeControlLegacy}
	garden = GardenCare{Version: 4, MaxTemperature: 35, LogLevel: "info"}
	gardenPath = ""
	loopRecorder = NewTimeSeriesRecorder(60)
	now := time.Now()
	for i := 7; i >= 0; i-- {
		loopRecorder.AddRecord(now.Add(-time.Duration(i) * loopInterval))
	}

	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if !maintainLoop() {
			b.Fatal("maintain loop failed")
		}
	}
}

// BenchmarkGardenSave measures the small atomic JSON state write used whenever care state changes.
func BenchmarkGardenSave(b *testing.B) {
	previousGarden, previousPath := garden, gardenPath
	b.Cleanup(func() { garden, gardenPath = previousGarden, previousPath })
	garden = GardenCare{Version: 4, MaxTemperature: 35, LogLevel: "info", RestoreLimit: 80, Status: "Maintaining charge limit"}
	gardenPath = filepath.Join(b.TempDir(), "garden.json")
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if err := saveGarden(); err != nil {
			b.Fatal(err)
		}
	}
}

// BenchmarkUnifiedTelemetryEncoding measures the daemon's JSON response shape without touching
// IOKit. Encoding is the part of telemetry serving the daemon owns; hardware sampling is outside it.
func BenchmarkUnifiedTelemetryEncoding(b *testing.B) {
	var snapshot powerinfo.PowerTelemetry
	snapshot.Adapter.InputVoltage = 20.15
	snapshot.Adapter.InputAmperage = 2.25
	snapshot.Battery.CycleCount = 248
	snapshot.Calculations.ACPower = 45.4
	snapshot.Calculations.BatteryPower = 17.2
	snapshot.Calculations.SystemPower = 28.1
	snapshot.Calculations.HealthByMaxCapacity = 94
	response := map[string]any{"power": snapshot, "calibration": map[string]any{"phase": "idle"}}
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		encoded, err := json.Marshal(response)
		if err != nil {
			b.Fatal(err)
		}
		if len(encoded) == 0 {
			b.Fatal("empty telemetry encoding")
		}
	}
}

// BenchmarkLoopRecorderAdd records the bounded maintain-loop history used for missed-loop detection.
func BenchmarkLoopRecorderAdd(b *testing.B) {
	recorder := NewTimeSeriesRecorder(60)
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		recorder.AddRecordNow()
	}
	if len(recorder.LastMaintainLoopTimes) > 60 {
		b.Fatal("loop recorder grew past its bound")
	}
}

func TestLoopRecorderStaysBoundedOverMultiYearEquivalentWrites(t *testing.T) {
	recorder := NewTimeSeriesRecorder(60)
	// Ten-second daemon loops for three years would be about 9.5 million entries unbounded.
	for i := 0; i < 10_000; i++ {
		recorder.AddRecordNow()
	}
	if len(recorder.LastMaintainLoopTimes) != 60 {
		t.Fatalf("loop recorder length = %d, want bounded 60", len(recorder.LastMaintainLoopTimes))
	}
	oldest := recorder.LastMaintainLoopTimes[0]
	for _, stamp := range recorder.LastMaintainLoopTimes[1:] {
		if stamp.Before(oldest) {
			t.Fatal("loop recorder order regressed")
		}
		oldest = stamp
	}
	if time.Since(recorder.LastMaintainLoopTimes[len(recorder.LastMaintainLoopTimes)-1]) > time.Minute {
		t.Fatal("latest loop record is stale")
	}
}

func TestGardenSaveUsesReplaceNotAppend(t *testing.T) {
	previousGarden, previousPath := garden, gardenPath
	t.Cleanup(func() { garden, gardenPath = previousGarden, previousPath })
	path := filepath.Join(t.TempDir(), "garden.json")
	gardenPath = path
	garden = GardenCare{Version: 4, MaxTemperature: 35, LogLevel: "info", RestoreLimit: 80}
	for i := 0; i < 100; i++ {
		garden.Status = "iteration"
		if err := saveGarden(); err != nil {
			t.Fatal(err)
		}
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if info.Size() > 4096 {
		t.Fatalf("garden state grew to %d bytes after repeated writes", info.Size())
	}
}
