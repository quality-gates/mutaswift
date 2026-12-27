# Production verification

On 27 December 2026, mutaswift ran the default rules on every Swift source under `Sources` at [f80f498](https://github.com/quality-gates/mutaswift/commit/f80f498). The run used coverage tracing with no path filters, rule filters, baseline, Git restriction, test selection or limit.

| Gate | Observed | Required |
| --- | ---: | ---: |
| MSI | 2,721 / 3,322 = 81.91% | 60% |
| Covered MSI | 2,721 / 3,087 = 88.14% | 80% |
| XCTest | 76 passed | 0 failures |
| messwift unusedcode, design, codesize | 0 findings | 0 findings |

The [report](self.json) records 2,721 kills, 341 survivors, 235 uncovered edits, 25 invalid edits and no timeouts. Each ID was unique and every row matched the discovery plan in order. Invalid edits count against both scores. SwiftPM edits that require individual builds run without tracing and count as covered. The [timeout replay](replay-3c684cb.json) belongs to the earlier run at `3c684cb`.

## Xcode projects and workspaces

`make uat-xcode` ran a SwiftUI app with hosted XCTest cases on an iPhone 17 simulator running iOS 27.0. The tests checked that the original project files stayed byte-for-byte unchanged.

* The app test asserted that `enabled()` returned true. Changing it to false failed the test. Changing the return value of `visible()` survived because the test checked only for a non-nil value. The third function never ran, so mutaswift marked its edit uncovered.
* The project run exited 4 with `--fail-on-escaped`. After the test asserted the value of `visible()`, replaying the survivor through the workspace killed it.
* A source file outside the app target appeared in the preview and disappeared from the actual run. Changing a `UInt8` literal from 255 to 256 produced a compiler error and counted as an invalid edit.
* A failing baseline and invalid selections exited 3 without writing a score to standard output.

A separate macOS framework used Swift Testing. Its test killed the Boolean edit in the framework. The report excluded the Boolean literal in the test bundle, even though the test folder was named `Checks`.

The run used Xcode 27.3 and Apple Swift 6.4.4 on macOS 26.7.3. These checks cover local builds on a Mac and an iOS simulator. They do not establish compatibility with every signing setup, build script, device or Xcode version.

## Swift packages

`make uat` passed 15 CLI cases, including custom production and test directories, Git selection outside `Sources`, failing baselines, invalid edits, timeouts and mixed XCTest and Swift Testing suites. Integration checks exercised thresholds, replay, per-test selection and reports.

All 80 [Pricing](../Benchmarks/Fixture) outcomes matched separate builds of the edited source. Tests killed 78 of the [Swift examples](../Benchmarks/gaps.md) with the defaults and the remaining 100 with `--extended`. The [follow-up checks](../Benchmarks/areas.md) killed 12 default edits. The [earlier verification report](https://github.com/quality-gates/mutaswift/blob/1b22d7d/Evidence/verification.md) records the paired timings for the change in default rules.

## Reproduce the production scores

Run `make verify` from the repository root. To check the saved results without running mutants, use these commands.

```sh
swift build -c release
.build/release/mutaswift --dry-run > .build/plan.json
python3 Scripts/check.py .build/plan.json Evidence/self.json
```

The tested Git tree IDs are `e19c13ed0708830b2e536535e76bf35b625037c3` for Sources and `111c396f0388d5e2cca6cf1fb83fc6ed6aa751bf` for Tests. The manifest blob is `c31a102a1610149fb6989f5e33f56cc58efed93e`. The messwift binary SHA-256 was `77032fd42e80d3237951db3b0151d57911d0d089485f6624c1ce6e5e6f032b92`. The command `../messwift/.build/release/messwift Sources text unusedcode,design,codesize` exited 0 with no output.
