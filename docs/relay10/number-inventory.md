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

## R4 closure amendments (13 Dec 2026)

- Explicitly unavailable positive battery watts are no longer evidence of a plug state, charging session, or measured charge rate. Availability is checked before sign inference.
- Persisted/corrupt measured values are revalidated at the derivation boundary: health must be finite and 0…100, capacity/design positive within hardware bounds, cycles bounded nonnegative, telemetry percent finite and 0…100, and watts finite within hardware bounds. Invalid values are unavailable and export blank rather than becoming NaN, negative precision, or invented trend evidence.
- Gregorian day-key differences use exact civil-date ordinal arithmetic. This preserves the existing DST-correct calendar-day semantics while making year-long trend scans linear and cheap enough for the 6,000-history property gate.
- Capacity/cycle trend copy now carries its actual evidence (`measuredDays` and calendar `spanDays`) instead of the vague word “recent”. The charge-plan copy names its three-hour measured-rate window. Exposure copy says it is measured from recorded hours in the last day.
- The order-independence property covers distinct timestamps plus exact duplicate rows. Two different rows claiming exactly the same instant are genuinely conflicting evidence; production keeps its documented stable-arrival resolution rather than pretending either ordering is objectively true. The synthetic clock-jump generator therefore keeps backward/forward jumps but gives independent rows distinct instants.

### R4.5 changed insight copy table

| English source | Portuguese translation |
|---|---|
| Measured from {hours} of readings in the last day. Time at high charge — not cycle count — is what ages a battery; the sailing band and a lower limit keep this number down. | Medido a partir de {hours} de leituras no último dia. O tempo com carga elevada — e não o número de ciclos — é o que envelhece uma bateria; o intervalo de oscilação e um limite mais baixo mantêm este número reduzido. |
| Measured decline: {rate} mAh/day, based on {measured} spanning {span}. At that rate the battery reaches 80% of design around {date}. This is a projection, not a guarantee — wear is not linear. | Declínio medido: {rate} mAh/dia, com base em {measured} ao longo de {span}. A esse ritmo, a bateria atinge 80% da capacidade de projecto por volta de {date}. É uma projeção, não uma garantia — o desgaste não é linear. |
| Cycles: {cycles} (measured rate {rate}/day, based on {measured} spanning {span}) — the next 100-cycle milestone lands around {date}. | Ciclos: {cycles} (taxa medida de {rate}/dia, com base em {measured} ao longo de {span}) — o próximo marco de 100 ciclos chega por volta de {date}. |
| Your measured charging rate over the last {window} is {rate}/hour. Charging {needed} takes about {hours} — start a one-shot Top Up at {start}. | A sua taxa de carga medida nas últimas {window} é de {rate}/hora. O carregamento de {needed} demora cerca de {hours} — inicie uma carga completa única em {start}. |
| {count} day / {count} days | {count} dia / {count} dias |
