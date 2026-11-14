#!/usr/bin/env python3
"""Read-only verification of the installed longevity profile."""
import hashlib, json, plistlib, re, subprocess, time
from datetime import datetime
from pathlib import Path

def api(endpoint):
    return json.loads(subprocess.check_output(['curl','--fail','--silent','--show-error','--max-time','5','--unix-socket','/var/run/batt.sock','http://localhost'+endpoint],stderr=subprocess.DEVNULL))

def capture():
    return {name: api(name) for name in ['/config','/garden','/garden/power','/adapter','/charging','/telemetry?power=0','/version']}

latest=hashlib.sha256(Path('NativeApp/Resources/batt').read_bytes()).digest()
last=''
for attempt in range(120):
    try:
        installed=hashlib.sha256(Path('/Library/Application Support/ChargeGarden/batt').read_bytes()).digest()
        observed=capture()
        state=json.loads(Path.home().joinpath('Library/Application Support/ChargeGarden/state.json').read_text())
        if installed==latest and observed['/config']['limit']==50 and state['preferences']['target']==50:break
        last='Waiting for updated helper and verified 50% profile'
    except (OSError,ValueError,subprocess.SubprocessError) as error:last=str(error)
    if attempt%15==0:print(last,flush=True)
    time.sleep(1)
else:raise SystemExit('Profile not ready: '+last)

battery=plistlib.loads(subprocess.check_output(['ioreg','-r','-c','AppleSmartBattery','-a']))[0]
config,care,power=observed['/config'],observed['/garden'],observed['/garden/power']
prefs=state['preferences']
checks={
    'installed helper matches current build':installed==latest,
    '50% target and 45–50% sailing':config['limit']==50 and config['lowerLimitDelta']==5,
    'heat protection at 35°C':care['heatEnabled'] and care['maxTemperature']==35,
    'automatic and manual discharge off':not care['automaticDischarge'] and care['dischargeTarget']==0,
    'adapter stays enabled':observed['/adapter'] and not care['ownsAdapter'],
    'no Top Up or calibration active':not care['topUp'] and observed['/telemetry?power=0']['calibration']['phase']=='Idle',
    'low power on both sources':power['battery']=='low' and power['adapter']=='low',
    'normal sleep policy':not config['preventIdleSleep'] and not config['preventSystemSleep'] and config['disableChargingPreSleep'],
    'manual sleep and clamshell discharge holds off':not care['manualSleep'] and not care['keepAwakeDuringDischarge'],
    'system sleep is enabled':bool(re.search(r'SleepDisabled\s+0',subprocess.check_output(['pmset','-g'],text=True))),
    'preferences match profile':prefs['target']==50 and prefs['allowBelow80'] and not prefs['keepAwake'] and not prefs['keepDisplayAwake'] and prefs['perUserLimits'],
    'charge controls visible':prefs['widgetOrder'][0]=='charge' and 'charge' not in prefs['hiddenWidgets'],
    'no scheduled calibration cycles added':not any(row.get('enabled') and row.get('action')=='calibration' for row in state['schedules']),
    'charging stopped above target':battery['CurrentCapacity']<50 or (not observed['/charging'] and not battery['IsCharging'] and battery['Amperage']<=0),
}
report={'time':datetime.now().isoformat(),'version':'3.1.0','checks':checks,'observed':observed,'battery':{key:battery.get(key) for key in ['CurrentCapacity','IsCharging','Amperage','Temperature']}}
Path('audit/longevity-live-3.1.0.json').write_text(json.dumps(report,indent=2)+'\n')
for name,ok in checks.items():print('PASS' if ok else 'FAIL',name)
if not all(checks.values()):raise SystemExit(1)
print('Passed',len(checks),'live longevity checks.')
