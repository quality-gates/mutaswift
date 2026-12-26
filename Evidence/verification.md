# Production verification

On 26 December 2026, release build `2cc90fc` ran the default catalog across all 12 files under Sources. There were no path or operator filters, baseline, diff restriction, test selection or limit. The run took 177.93 seconds on an Apple M3 with concurrent benchmark activity.

| Gate | Observed | Required |
| --- | ---: | ---: |
| MSI | 892 / 1,119 = 79.71% | 60% |
| Covered MSI | 892 / 965 = 92.44% | 80% |
| XCTest | 26 passed | 0 failures |
| messwift unusedcode, design, codesize | 0 findings | 0 findings |

The [report](self.json) has 892 kills, 71 survivors, 154 uncovered edits, two invalid edits and zero timeouts. The invalid edits at Options.swift line 149 and TestSelection.swift line 27 count against both scores. The scores describe the default catalog only. Every ID was unique. A fresh discovery run matched all mutation records in order.

The integration check reproduced the Pricing outcomes, checked single-edit replay, score rejection, survivor baselines, GitLab and summary output, and matched per-test results against the whole suite. The first six edits also matched individual builds run serially. A separate Swift Testing case produced three kills, four survivors and 24 uncovered edits. The Git diff against `09ac975` selected nine edits in the two corrected source files.

An independent read-only review returned PASS+NOTES after regression tests were added for SIGTERM following partial test output and Git hunks separated by CRLF source lines. The [benchmark](../Benchmarks/comparison.md) covers one fixture.

## Reproduce

Use `make verify` to rerun all gates. To check this saved result without executing mutants, run the following from the repository root.

```sh
swift build -c release
.build/release/mutaswift --dry-run > .build/plan.json
python3 Scripts/check.py .build/plan.json Evidence/self.json
```

The tested Git tree IDs are `7f11696dd3a324a8f519cae2e8d72fcceff327fa` for Sources and `aea4864746339b1b318019c5f4f00cb828935421` for Tests. The manifest blob is `c31a102a1610149fb6989f5e33f56cc58efed93e`. The messwift binary SHA-256 was `77032fd42e80d3237951db3b0151d57911d0d089485f6624c1ce6e5e6f032b92`. The command `../messwift/.build/release/messwift Sources text unusedcode,design,codesize` exited 0 with no output.
