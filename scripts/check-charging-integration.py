#!/usr/bin/env python3
"""Opt-in real charging transition check; restores original target in finally."""
import argparse, datetime, hashlib, json, plistlib, re, subprocess, time
from pathlib import Path
parser=argparse.ArgumentParser();parser.add_argument('--exercise-hardware',action='store_true');args=parser.parse_args()
if not args.exercise_hardware: parser.error('Pass --exercise-hardware to authorize brief real charging changes')
if hashlib.sha256(Path('NativeApp/Resources/batt').read_bytes()).digest()!=hashlib.sha256(Path('/Library/Application Support/ChargeGarden/batt').read_bytes()).digest():raise SystemExit('Installed helper differs from current build; finish helper update first')
def api(path,payload=None,method=None):
 cmd=['curl','--fail-with-body','--silent','--show-error','--max-time','8','--unix-socket','/var/run/batt.sock','-X',method or ('PUT' if payload is not None else 'GET'),'http://localhost'+path]
 if payload is not None:cmd+=['-H','Content-Type: application/json','--data',json.dumps(payload)]
 result=subprocess.run(cmd,capture_output=True,text=True)
 if result.returncode:raise RuntimeError(path+': '+result.stdout+' '+result.stderr)
 return json.loads(result.stdout)
def battery():
 data=plistlib.loads(subprocess.check_output(['ioreg','-r','-c','AppleSmartBattery','-a']))[0]
 result={key:data.get(key) for key in ['CurrentCapacity','IsCharging','ExternalConnected','AppleRawExternalConnected','Amperage']}
 result['physicalAdapterPresent']=bool(data.get('AppleRawExternalConnected') or data.get('AdapterDetails',{}).get('Watts',0)>0)
 return result
def observe(name,predicate,timeout=12):
 deadline=time.monotonic()+timeout
 while True:
  snapshot={'name':name,'care':api('/garden'),'adapterEnabled':api('/adapter'),'chargingEnabled':api('/charging'),'battery':battery(),'calibration':api('/telemetry?power=0')['calibration']}
  if predicate(snapshot):break
  if time.monotonic()>=deadline:raise AssertionError(name+' failed: '+json.dumps(snapshot))
  time.sleep(0.5)
 report['checks'].append(snapshot);print('PASS',name,flush=True)
power=api('/garden/power')
def sleep_disabled():
 return int(re.search(r'SleepDisabled\s+([01])',subprocess.check_output(['pmset','-g'],text=True)).group(1))
original_sleep=sleep_disabled()
config=api('/config');care=api('/garden');calibration=api('/telemetry?power=0')['calibration'];current=battery()
if calibration['phase']!='Idle' or care['topUp'] or care['paused'] or care['ownsAdapter'] or care['automaticDischarge'] or care['heatEnabled'] or care['manualSleep']:raise SystemExit('Existing active policies/session: leaving hardware untouched')
if not current['physicalAdapterPresent'] or current['CurrentCapacity']<=25:raise SystemExit('Connected adapter and battery above 25% required')
report={'time':datetime.datetime.now().isoformat(),'originalConfig':config,'checks':[],'restored':False}
try:
 api('/garden',{'action':'pause'})
 observe('pause disables charging',lambda x:not x['chargingEnabled'] and x['adapterEnabled'] and x['care']['paused'])
 api('/garden',{'action':'target','target':current['CurrentCapacity']-1,'discharge':True})
 time.sleep(6)  # Survive the next normal charging loop.
 observe('discharge disables adapter',lambda x:not x['adapterEnabled'] and x['care']['ownsAdapter'] and x['battery']['physicalAdapterPresent'])
 api('/garden',{'action':'topup'})
 observe('top-up restores adapter during discharge',lambda x:x['adapterEnabled'] and x['care']['topUp'] and not x['care']['ownsAdapter'] and x['chargingEnabled'])
 observe('top-up produces actual charging',lambda x:x['battery']['IsCharging'] and (x['battery']['Amperage'] or 0)>0 and x['care']['topUp'],timeout=60)
 api('/garden',{'action':'cancel'});api('/garden',{'action':'target','target':config['limit']})
 api('/calibration/start',{},'POST');api('/calibration/pause',{},'POST')
 time.sleep(6)
 observe('paused calibration retains ownership',lambda x:x['calibration']['paused'] and x['calibration']['phase']!='Idle' and x['adapterEnabled'] and not x['chargingEnabled'])
 api('/calibration/resume',{},'POST')
 observe('calibration resume enables charging',lambda x:not x['calibration']['paused'] and x['chargingEnabled'] and x['adapterEnabled'])
 api('/calibration/cancel',{},'POST')
 observe('calibration cancel restores target',lambda x:x['calibration']['phase']=='Idle' and api('/config')['limit']==config['limit'] and x['adapterEnabled'])
 api('/garden',{'heatEnabled':True,'maxTemperature':25})
 observe('heat protection pauses charging',lambda x:x['care']['heatHeld'] and not x['chargingEnabled'] and x['adapterEnabled'])
 api('/garden',{'heatEnabled':False,'maxTemperature':care['maxTemperature']})
 observe('heat protection releases its hold',lambda x:not x['care']['heatHeld'])
 api('/garden/sleep',{'enabled':True,'threshold':20,'onUnplug':True,'minutes':1})
 observe('manual sleep prevention changes system policy',lambda x:x['care']['manualSleep'] and sleep_disabled()==1)
 api('/garden/sleep',{'enabled':False,'threshold':20,'onUnplug':True,'minutes':0})
 observe('manual sleep stop restores system policy',lambda x:not x['care']['manualSleep'] and sleep_disabled()==original_sleep)
 api('/garden/power',{'source':'adapter','mode':'low'})
 observe('low power mode changes adapter policy',lambda x:api('/garden/power')['adapter']=='low')
 api('/garden/power',{'source':'adapter','mode':power['adapter']})
 observe('power mode restores original adapter policy',lambda x:api('/garden/power')['adapter']==power['adapter'])
 try:
  energy=api('/garden/energy');report['energySampler']={'count':len(energy.get('processes',[])),'available':True}
 except RuntimeError as e:report['energySampler']={'available':False,'error':str(e)[-300:]}
finally:
 try:
  if api('/telemetry?power=0')['calibration']['phase']!='Idle':api('/calibration/cancel',{},'POST')
  api('/garden/sleep',{'enabled':False,'threshold':20,'onUnplug':True,'minutes':0})
  api('/garden',{'heatEnabled':care['heatEnabled'],'maxTemperature':care['maxTemperature']})
  api('/garden/power',{'source':'adapter','mode':power['adapter']})
  api('/garden',{'action':'cancel'});api('/garden',{'action':'target','target':config['limit']})
  api('/lower-limit-delta',config['lowerLimitDelta'])
  report['restored']=api('/config')['limit']==config['limit'] and api('/adapter') and sleep_disabled()==original_sleep and api('/garden/power')==power and not api('/garden')['heatEnabled']
 finally:
  Path('audit/charging-integration-3.0.1.json').write_text(json.dumps(report,indent=2)+'\n')
print('Hardware checks:',len(report['checks']),'original settings restored:',report['restored'])
