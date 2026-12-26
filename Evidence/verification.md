# Production verification

On 26 December 2026, mutaswift ran the default rules on all Swift files under `Sources` at `3c684cb`. The run used coverage tracing. It had no path filters, rule filters, baseline, Git restriction, test selection or limit.

| Gate | Observed | Required |
| --- | ---: | ---: |
| MSI | 2,389 / 2,913 = 82.01% | 60% |
| Covered MSI | 2,389 / 2,696 = 88.61% | 80% |
| XCTest | 67 passed | 0 failures |
| messwift unusedcode, design, codesize | 0 findings | 0 findings |

The [report](self.json) records 2,389 kills, 277 survivors, 217 uncovered edits, 25 invalid edits and 5 timeouts. Every ID was unique. Each row matched the discovery plan in order. Invalid edits and timeouts count against both scores. Edits that require an individual build run the whole suite without tracing and count as covered.

The production run overlapped with other checks. All five timeouts were killed on [individual replay](replay.json) with `--coverage --jobs 1 --batch-size 1` and the same timeout. The original report and scores retain the timeouts. The first Pricing comparison also recorded four timeouts. An unchanged repeat of `make uat` passed. The cause of the delays is unknown.

## What changed in the default rules?

On the same source tree, the new defaults kept all 2,428 edits from v0.1.2 and added 485. Of those additions, tests killed 364, 55 survived, 41 were uncovered, 20 were invalid and 5 timed out. The combined `--extended --exhaustive` plan contained 6,626 distinct edits. Every default ID matched across flag combinations.

In a cart test, checking for membership caught a missing append but missed an item inserted at the front. Checking the order killed the surviving mutant on replay. On [Pricing](../Benchmarks/Fixture), the default rules produced 38 distinct changes in output, up from 28 on the same inputs. The [comparison](../Benchmarks/comparison.md) explains how the probe distinguishes outputs.

## Acceptance and negative tests

`make uat` ran 14 CLI cases, including duplicate and missing IDs, invalid source and edits, failing baselines, timeouts, Git selection and mixed test frameworks. Integration tests checked replay, thresholds, reporting, baselines and per-test selection. A Swift Testing fixture recorded four kills, six survivors and 33 uncovered edits.

All 80 Pricing outcomes with both optional catalogs enabled matched separate SwiftPM builds of the actual edits. Each [Swift example](../Benchmarks/gaps.md) changed output across five runs. The generated XCTest suite killed 78 edits using the defaults and the remaining 100 with `--extended`. The [follow-up checks](../Benchmarks/areas.md) found 12 exact matches by default and two more with `--extended`. XCTest killed all 12 default edits. Task detachment and a build target change remain outside these rules.

## Default Pricing benchmark

The benchmark alternated which binary ran first across five pairs on an eight-core Apple M3 with macOS 26.7.3 and Apple Swift 6.4.4. Each time includes startup, the package build, testing with coverage and JSON output. The reports stayed identical across repetitions for each binary. All 31 previous outcomes were unchanged. Tests killed all 12 additional edits.

| Build | Seconds in trial order | Median in seconds |
| --- | --- | ---: |
| v0.1.2 | 4.089, 3.745, 3.724, 3.729, 3.744 | 3.744 |
| `3c684cb` | 4.002, 3.911, 4.018, 3.976, 3.956 | 3.976 |

Median runtime increased by 6.2% for 38.7% more edits. This sample has no dependencies. Larger packages with more individual builds can take longer. To repeat the comparison, build v0.1.2 in a separate checkout. From this checkout run `python3 Benchmarks/defaults.py /path/to/old/mutaswift .build/release/mutaswift`. Add `--discovery-only` to check the catalog without running tests.

## Reproduce the production scores

Run `make verify` from the repository root. To check the saved results without running mutants, use these commands.

```sh
swift build -c release
.build/release/mutaswift --dry-run > .build/plan.json
python3 Scripts/check.py .build/plan.json Evidence/self.json
```

The tested Git tree IDs are `2ccae796503304556baac5c7608765f631836533` for Sources and `81f72f233b717a9c794917a4c7da8609d31f54d6` for Tests. The manifest blob is `c31a102a1610149fb6989f5e33f56cc58efed93e`. The messwift binary SHA-256 was `77032fd42e80d3237951db3b0151d57911d0d089485f6624c1ce6e5e6f032b92`. The command `../messwift/.build/release/messwift Sources text unusedcode,design,codesize` exited 0 with no output.
