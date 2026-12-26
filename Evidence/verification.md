# Production verification

On 26 December 2026, mutaswift 0.1.2 ran the default catalog on all 17 files under Sources at `fc40f5a`. No path or operator filters, baseline, diff restriction, test selection or limit were active.

| Gate | Observed | Required |
| --- | ---: | ---: |
| MSI | 1,750 / 2,049 = 85.41% | 60% |
| Covered MSI | 1,750 / 1,886 = 92.79% | 80% |
| XCTest | 53 passed | 0 failures |
| messwift unusedcode, design, codesize | 0 findings | 0 findings |

The [report](self.json) records 1,750 kills, 131 survivors, 163 uncovered edits, 5 invalid edits and 0 timeouts. Invalid edits and timeouts count against both scores. Every ID was unique and every row matched the discovery plan in order. With both optional catalogs enabled, a separate dry run on Sources produced 5,583 unique edits. The scores above cover the default catalog only.

## Acceptance and negative tests

`make uat` ran 13 CLI cases, including duplicate and missing IDs, invalid source and edits, failing baselines, an infinite loop, Git selection and mixed test frameworks. The integration suite checked replay, thresholds, reporting, baselines and per-test selection. A separate Swift Testing fixture recorded three kills, four survivors and 24 uncovered edits.

All 78 Pricing results with both catalogs enabled matched separate SwiftPM builds of the actual edits. Each of the [178 survey edits](../Benchmarks/gaps.md) changed output across five runs and was killed by the generated SwiftPM suite. The [follow-up survey](../Benchmarks/areas.md) found three exact matches in 16 new examples.

Independent review caught a precedence error in negative literals before member access. Swift rejects `-3.description` because it negates a string. Grouping the replacement as `(-3)` made the direct and batched results identical. Review returned PASS+NOTES after the fix.

## Extended Pricing benchmark

The runner originally rebuilt for each extended edit. Batching nine expression kinds cut the number of `swift build` calls from 21 to seven, including the initial build. An untimed run counted calls with a forwarding script on PATH. All five timed pairs produced identical JSON results in discovery order, with 18 kills and two invalid edits.

| Runner | Wall times in seconds | Median |
| --- | --- | ---: |
| Individual builds | 21.257, 21.878, 25.049, 25.256, 23.853 | 23.853 |
| Batched expressions | 8.792, 8.889, 10.358, 9.141, 9.375 | 9.141 |

Median elapsed time fell 61.7% on the 20 extended Pricing edits. The slowest batched run was faster than the fastest individual run. These measurements include CLI startup, building, testing and reporting on an eight-core Apple M3 running macOS 26.7.3 with Apple Swift 6.4.4. Other verification jobs ran concurrently. Larger packages and structural edits can have different costs.

To reproduce, build two release binaries from the same tree. For the individual baseline, replace only `Sources/Core/Runner.swift` with the version at `a05447b` in a disposable checkout. Run `python3 Benchmarks/extended.py path/to/individual path/to/batched`. See also the [earlier tool comparison](../Benchmarks/comparison.md).

## Reproduce

Use `make verify` to rerun all gates. To check this saved result without executing mutants, run the following from the repository root.

```sh
swift build -c release
.build/release/mutaswift --dry-run > .build/plan.json
python3 Scripts/check.py .build/plan.json Evidence/self.json
```

The tested Git tree IDs are `730dabfad229e9ff5d873168fb0186a24032f67a` for Sources and `8cb19e044ce4f61b5e6f61a3c65a26079266dd96` for Tests. The manifest blob is `c31a102a1610149fb6989f5e33f56cc58efed93e`. The messwift binary SHA-256 was `77032fd42e80d3237951db3b0151d57911d0d089485f6624c1ce6e5e6f032b92`. The command `../messwift/.build/release/messwift Sources text unusedcode,design,codesize` exited 0 with no output.
