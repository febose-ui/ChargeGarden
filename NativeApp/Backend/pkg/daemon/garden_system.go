package daemon

/*
#cgo LDFLAGS: -framework IOKit -framework CoreFoundation
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
extern CFDictionaryRef IOPMCopySystemPowerSettings(void);
static int gardenPhysicalAdapter(void) {
 io_service_t battery=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSmartBattery"));
 if(!battery)return -1;
 CFTypeRef value=IORegistryEntryCreateCFProperty(battery,CFSTR("AppleRawExternalConnected"),kCFAllocatorDefault,0);
 if(!value)value=IORegistryEntryCreateCFProperty(battery,CFSTR("ExternalConnected"),kCFAllocatorDefault,0);
 int result=-1;
 if(value && CFGetTypeID(value)==CFBooleanGetTypeID())result=CFBooleanGetValue((CFBooleanRef)value)?1:0;
 if(value)CFRelease(value);
 // Software adapter disable also clears ExternalConnected. AdapterDetails
 // retains the currently negotiated charger while the cable remains attached.
 if(result==0){
  CFTypeRef details=IORegistryEntryCreateCFProperty(battery,CFSTR("AdapterDetails"),kCFAllocatorDefault,0);
  if(details && CFGetTypeID(details)==CFDictionaryGetTypeID()){
   CFTypeRef watts=CFDictionaryGetValue((CFDictionaryRef)details,CFSTR("Watts"));int rated=0;
   if(watts && CFGetTypeID(watts)==CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)watts,kCFNumberIntType,&rated) && rated>0)result=1;
  }
  if(details)CFRelease(details);
 }
 IOObjectRelease(battery);return result;
}
static int gardenChargingOverride(void) {
 CFDictionaryRef settings=IOPMCopySystemPowerSettings();if(!settings)return -1;
 const void *info=CFDictionaryGetValue(settings,CFSTR("BatteryGaugingMitigationInfo"));
 if(!info)info=CFDictionaryGetValue(settings,CFSTR("batteryGaugingMitigationInfo"));
 int answer=-1;
 if(info && CFGetTypeID(info)==CFDictionaryGetTypeID()){
  const void *value=CFDictionaryGetValue((CFDictionaryRef)info,CFSTR("ChargingOverride"));
  if(value && CFGetTypeID(value)==CFBooleanGetTypeID())answer=CFBooleanGetValue((CFBooleanRef)value)?1:0;
  else if(value && CFGetTypeID(value)==CFNumberGetTypeID()){int number=0;CFNumberGetValue((CFNumberRef)value,kCFNumberIntType,&number);answer=number?1:0;}
 }
 CFRelease(settings);return answer;
}
*/
import "C"
import (
	"fmt"

	"github.com/charlie0129/batt/pkg/apierror"
)

func readPhysicalAdapter() (bool, error) {
	value := int(C.gardenPhysicalAdapter())
	if value < 0 {
		return false, fmt.Errorf("physical adapter state unavailable")
	}
	return value == 1, nil
}

var gardenSystemOverride = func() bool { return C.gardenChargingOverride() == 1 }

func observeGardenSystemCalibration() {
	active := gardenSystemOverride()
	gardenMu.Lock()
	previous := garden.SystemOverride
	garden.SystemOverride = active
	continuation := garden.AfterMacOSCalibration
	if previous != active {
		_ = saveGarden()
	}
	gardenMu.Unlock()
	// An interrupted internal calibration is exactly the session the "continue" preference
	// wants to resume. startCalibration now treats an active session as a continuation, so
	// only the automatic "discharge to limit" branch must stay out while one is active.
	if !previous || active || (continuation != "continue" && calibrationOwnsChargeLimit()) {
		return
	}
	if continuation == "continue" {
		if err := startCalibration(10, 0); err != nil {
			gardenMu.Lock()
			setGardenLastErrorLocked(apierror.CodeCalibrationStartFailed, err)
			_ = saveGarden()
			gardenMu.Unlock()
		}
	} else if capabilities.AdapterControl {
		gardenMu.Lock()
		garden.DischargeTarget = conf.UpperLimit()
		_ = saveGarden()
		gardenMu.Unlock()
	}
}
