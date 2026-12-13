# R4 number inventory and evidence policy

This inventory is the R4 starting audit. “Measured” means the value came from IOKit, the helper, or a stored measured row. “Derived” means a documented calculation from measured operands. “Estimated” means a projection whose inputs and confidence are visible to the user or omitted when insufficient. “Unavailable” must remain unavailable; it must not become zero, a copied stale value, or an invented projection.

| Number / copy surface | Unit and formula or source | Classification | Missing/corrupt contract |
| --- | --- | --- | --- |
| Battery percentage, hardware percentage | IOKit/`BatterySnapshot` percent, with hardware percent used when reported | measured | unavailable when the read did not carry a plausible value; never forced to 0 |
| Nominal, maximum and design capacity | mAh from IOKit capacity keys | measured | positive operands only; missing keys are unavailable |
| Battery health percentage | `100 × rawMaximumCapacity / designCapacity`, rounded then clamped to 0…100 in `BatterySnapshot.maximumHealth` | derived | unavailable without positive measured operands; corrupt/non-finite ratios are unavailable, never negative or above 100 |
| Cycle count | integer IOKit `CycleCount` | measured | negative, fractional, huge or non-finite values rejected; real zero remains measured |
| Battery voltage | volts from the battery terminal-voltage key | measured | zero/negative/sentinel values unavailable |
| Battery current | signed amperes exactly as reported after unit conversion | measured | stored independently so missing/implausible voltage does not erase real current |
| Battery power | signed watts, `voltage × current` when both operands are measured; retained measured nonzero watts are evidence | derived | sign is preserved; negative means discharge, positive charge; unavailable when operands are absent |
| Adapter input/output and conversion loss | adapter watts/voltage/current from IOKit; loss is adapter input minus delivered system/battery power where both ends exist | measured/derived | loss is not invented when either end is missing; nonnegative display bounds apply |
| System power / power consumption | measured system watts when present, otherwise documented battery-power compatibility policy in `MeasuredConsumption` | measured/derived | never negative for consumption; contradictory negative discharge while charging rejected |
| Battery temperature | `(raw / 10) − 273.15` °C | derived measurement | accepted only in the documented −20…100 °C sanity band; Fahrenheit is display conversion only |
| Time to limit/full/empty | energy remaining ÷ measured power. Capacity energy uses measured/design capacity and measured voltage; charging power uses measured positive battery watts, runtime uses measured negative discharge magnitude. Results are rounded to minutes and low confidence is explicit. | estimated | unavailable without measured operands or plausible sign; capped rather than allowing absurd durations; no interpolation from stale/gapped rows |
| macOS time estimate | OS estimate accepted only when it matches the observed charging/discharging condition | measured OS estimate | mismatched or missing OS estimate remains unavailable and never overrides measured evidence |
| Charging exposure hours | integrate contiguous recorded intervals with known plug state; gaps over 900 s ignored | derived history aggregate | plugged + battery hours must equal recorded hours; unknown plug state is not counted as either |
| Charging sessions | contiguous plugged/charging intervals, split across recording gaps; average watts and percent gained are means over measured rows | derived history aggregate | sessions never overlap; open sessions stay open; corrupt order/duplicates normalised before use |
| Charge/discharge rate | percent-per-hour or watts over adjacent measured telemetry points | derived history estimate | unavailable for nonpositive/implausible intervals or non-finite operands |
| Capacity retention/trend | least-squares slope over measured daily capacity rows; report only after the documented measured-day and span thresholds | derived trend | sparse or flat/rising data is “not enough evidence”/not declined, never an invented end-of-life date |
| Cycle trend and milestones | cycles/day over real calendar span using only days reporting `CycleCount`; next-100/1000 dates are projections | derived trend | needs documented measured-day count and positive cycle increase; missing fields are not zero-filled |
| Last full charge | observed saturation event persisted in `battery-milestones.json` | measured event | future/corrupt timestamps rejected; no historical date guessed; one event cannot fire twice after restore |
| Daily energy/power history rows | measured samples retained per calendar day using calendar components, not fixed 86,400 s arithmetic | measured history | missing operands stay unmeasured per field; DST/23/25-hour days use calendar keys |
| Telemetry graph values | measured percent/temperature/power/health/cycles with availability flags | measured history | gaps render as holes; absent health/cycles are not zero-filled; corrupt numeric values rejected |
| CSV export values | stored measured values written in export locale-stable form | measured/derived history | missing operands export as blank cells rather than zero or guessed text |
| Charge limit, sailing range, target, calibration and sleep thresholds | user configuration in percent/°C/minutes | configuration, not measurement | validated against documented bounds; errors are typed and localised |
| App energy/power use | helper/system energy telemetry where available | measured system telemetry | unavailable when helper/power telemetry or required operands are absent |

## R4 implementation consequences

The inventory exposed one remaining user-visible honesty defect before property expansion: measured time estimates were only upper-bounded indirectly by their operands. A very small measured charge/discharge power could produce an implausibly large duration. R4 therefore adds a documented 24-hour presentation cap with explicit “more than 24 hours” copy instead of pretending precision, plus deterministic property evidence for boundedness and monotonicity.

Existing implementation facts that R4 keeps rather than redoes: history rows are chronology-normalised before retention; exposure/session math ignores long recording gaps; measured availability flags distinguish real zero cycles from missing cycle fields; capacity trend refuses positive/flat slopes as decline evidence; health ratios are clamped to 0…100; calendar day keys avoid fixed-duration DST errors; and CSV blanks represent missing operands.
