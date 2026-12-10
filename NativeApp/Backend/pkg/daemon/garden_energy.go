package daemon

import (
	"bytes"
	"context"
	"encoding/xml"
	"fmt"
	"github.com/gin-gonic/gin"

	"github.com/charlie0129/batt/pkg/apierror"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

type energyProcess struct {
	PID    int     `json:"pid"`
	Name   string  `json:"name"`
	Impact float64 `json:"impact"`
}

var energyMu sync.Mutex
var energyAt time.Time
var energyCached []energyProcess
var sampleGardenEnergy = func() ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	return exec.CommandContext(ctx, "/usr/bin/powermetrics", "--samplers", "tasks", "--show-process-energy", "--format", "plist", "-i", "1000", "-n", "1").Output()
}

func decodePlistElement(d *xml.Decoder, start xml.StartElement) (any, error) {
	switch start.Name.Local {
	case "plist":
		for {
			token, err := d.Token()
			if err != nil {
				return nil, err
			}
			if element, ok := token.(xml.StartElement); ok {
				return decodePlistElement(d, element)
			}
		}
	case "dict":
		result := map[string]any{}
		key := ""
		for {
			token, err := d.Token()
			if err != nil {
				return nil, err
			}
			switch v := token.(type) {
			case xml.StartElement:
				if v.Name.Local == "key" {
					if err = d.DecodeElement(&key, &v); err != nil {
						return nil, err
					}
				} else {
					value, err := decodePlistElement(d, v)
					if err != nil {
						return nil, err
					}
					result[key] = value
				}
			case xml.EndElement:
				if v.Name == start.Name {
					return result, nil
				}
			}
		}
	case "array":
		result := []any{}
		for {
			token, err := d.Token()
			if err != nil {
				return nil, err
			}
			switch v := token.(type) {
			case xml.StartElement:
				value, err := decodePlistElement(d, v)
				if err != nil {
					return nil, err
				}
				result = append(result, value)
			case xml.EndElement:
				if v.Name == start.Name {
					return result, nil
				}
			}
		}
	default:
		var text string
		if err := d.DecodeElement(&text, &start); err != nil {
			return nil, err
		}
		if start.Name.Local == "integer" || start.Name.Local == "real" {
			return strconv.ParseFloat(text, 64)
		}
		return text, nil
	}
}
func parseEnergyProcesses(data []byte) ([]energyProcess, error) {
	// powermetrics emits NUL-separated property lists, one per sample.
	data = bytes.SplitN(data, []byte{0}, 2)[0]
	decoder := xml.NewDecoder(bytes.NewReader(data))
	var root any
	for {
		token, err := decoder.Token()
		if err != nil {
			return nil, err
		}
		if start, ok := token.(xml.StartElement); ok {
			root, err = decodePlistElement(decoder, start)
			if err != nil {
				return nil, err
			}
			break
		}
	}
	processes := []energyProcess{}
	seen := map[int]bool{}
	var visit func(any)
	visit = func(value any) {
		switch v := value.(type) {
		case map[string]any:
			pid, pidOK := v["pid"].(float64)
			impact, impactOK := v["energy_impact_per_s"].(float64)
			if !impactOK {
				impact, impactOK = v["energy_impact"].(float64)
			}
			name, _ := v["name"].(string)
			if name == "" {
				name, _ = v["command"].(string)
			}
			if pidOK && impactOK && pid > 0 && !seen[int(pid)] {
				processes = append(processes, energyProcess{int(pid), name, impact})
				seen[int(pid)] = true
			}
			for _, child := range v {
				visit(child)
			}
		case []any:
			for _, child := range v {
				visit(child)
			}
		}
	}
	visit(root)
	if len(processes) == 0 {
		return nil, fmt.Errorf("powermetrics returned no process energy measurements")
	}
	return processes, nil
}
func getGardenEnergy(c *gin.Context) {
	energyMu.Lock()
	defer energyMu.Unlock()
	if time.Since(energyAt) > 15*time.Second || energyCached == nil {
		data, err := sampleGardenEnergy()
		if err != nil {
			writeAPIError(c, 503, apierror.CodeEnergySamplerUnavailable, err)
			return
		}
		processes, err := parseEnergyProcesses(data)
		if err != nil {
			writeAPIError(c, 503, apierror.CodeEnergySamplerUnavailable, err)
			return
		}
		energyCached = processes
		energyAt = time.Now()
	}
	c.JSON(200, gin.H{"processes": energyCached, "sampledAt": energyAt, "source": "powermetrics", "unit": "energy-impact"})
}

var gardenPowerCommand = func(args ...string) ([]byte, error) { return exec.Command("/usr/bin/pmset", args...).CombinedOutput() }

var (
	highPowerModeRE = regexp.MustCompile(`highpowermode\s+1|powermode\s+2`)
	lowPowerModeRE  = regexp.MustCompile(`lowpowermode\s+1|powermode\s+1`)
	powerCapsMu     sync.Mutex
	powerCapsCached []byte
)

func gardenPowerCaps() ([]byte, error) {
	powerCapsMu.Lock()
	defer powerCapsMu.Unlock()
	if powerCapsCached != nil {
		return powerCapsCached, nil
	}
	caps, err := gardenPowerCommand("-g", "cap")
	if err != nil {
		return nil, err
	}
	powerCapsCached = caps
	return caps, nil
}

func getGardenPower(c *gin.Context) {
	caps, err := gardenPowerCaps()
	if err != nil {
		writeAPIError(c, 503, apierror.CodePowerCapabilitiesUnavailable, err)
		return
	}
	settings, err := gardenPowerCommand("-g", "custom")
	if err != nil {
		writeAPIError(c, 503, apierror.CodePowerStateReadFailed, err)
		return
	}
	sections := strings.Split(string(settings), "AC Power:")
	mode := func(text string) string {
		if highPowerModeRE.MatchString(text) {
			return "high"
		}
		if lowPowerModeRE.MatchString(text) {
			return "low"
		}
		return "automatic"
	}
	battery, adapter := "automatic", "automatic"
	if len(sections) > 0 {
		battery = mode(sections[0])
	}
	if len(sections) > 1 {
		adapter = mode(sections[1])
	}
	c.JSON(200, gin.H{"battery": battery, "adapter": adapter, "highSupported": strings.Contains(strings.ToLower(string(caps)), "highpowermode"), "lowSupported": strings.Contains(strings.ToLower(string(caps)), "lowpowermode")})
}
func powerArguments(source, mode string, highSupported bool) ([]string, error) {
	sourceFlag := map[string]string{"battery": "-b", "adapter": "-c", "both": "-a"}[source]
	if sourceFlag == "" {
		return nil, apierror.NewDetail(apierror.CodeInvalidPowerSource, "invalid power source")
	}
	switch mode {
	case "automatic":
		if highSupported {
			return []string{sourceFlag, "powermode", "0"}, nil
		}
		return []string{sourceFlag, "lowpowermode", "0"}, nil
	case "low":
		if highSupported {
			return []string{sourceFlag, "powermode", "1"}, nil
		}
		return []string{sourceFlag, "lowpowermode", "1"}, nil
	case "high":
		if !highSupported {
			return nil, apierror.NewDetail(apierror.CodeHighPowerUnsupported, "High Power Mode is not supported by this Mac")
		}
		return []string{sourceFlag, "powermode", "2"}, nil
	default:
		return nil, apierror.NewDetail(apierror.CodeInvalidPowerMode, "invalid power mode")
	}
}
