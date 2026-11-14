#!/usr/bin/env python3
"""Summarise a `sample` file: main-thread busy milliseconds and ChargeGarden's own top frames."""
import re, collections, sys
t = open(sys.argv[1]).read()
heads = [m.start() for m in re.finditer(r'\n    (\d+) Thread_[^\n]*', t)]
m = t[heads[0]:heads[1]]
tot = int(re.search(r'(\d+) Thread_', m).group(1)); idle = max(int(x) for x in re.findall(r'(\d+) mach_msg2_trap', m))
print('main busy ms', tot - idle, 'of', tot)
c = collections.Counter()
for n, f in re.findall(r'(\d+) ([^\n]+?)  \(in ChargeGarden\)', m):
    c[f[:110]] = max(c[f[:110]], int(n))
for f, n in c.most_common(8):
    if n < tot - 5: print(n, f)
