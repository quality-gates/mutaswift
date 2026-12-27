# Comparing Swift mutation tools

This lab compares one small SwiftPM library and four XCTest methods. Pricing has no dependencies. It covers membership, discounts, a fallback price, text casing, offer order, flag masking and a cart update.

## Which faults did the tools generate?

The mutaswift rows use the [verified build](https://github.com/quality-gates/mutaswift/blob/1b22d7d/Evidence/verification.md). The other rows come from the [earlier comparison](https://github.com/quality-gates/mutaswift/blob/v0.1.2/Benchmarks/comparison.md) on the same fixture. The new defaults produced 38 distinct changes in behavior, up from 28. For example, inserting tea before milk now changes the observed order of the cart.

| Tool | Candidates checked | Distinct changed outputs | Witnesses matched | Killed by XCTest | Survived |
| --- | ---: | ---: | ---: | ---: | ---: |
| mutaswift with `--exhaustive` | 70 | 63 | 14/14 | 66 | 4 |
| mutaswift | 43 | 38 | 14/14 | 41 | 2 |
| [Swift Mutation Testing 1.7.1](https://github.com/ericodx/swift-mutation-testing/releases/tag/v1.7.1), experimental tier | 9 | 9 | 6/14 | 9 | 0 |
| [Muter 17](https://github.com/muter-mutation-testing/muter/releases/tag/17), all operators | 5 | 5 | 3/14 | 5 | 0 |
| [UniversalMutator b343f94](https://github.com/agroce/universalmutator/tree/b343f949a574964c85343e7f295b2a04b9f51d45), Swift rules | 67 of 156 | 47 | 10/14 | Unmeasured | Unmeasured |

The probe in `compare.py` compiles each proposed source change as a separate Swift type. It records one vector of outputs per edit. Inputs include quantities from -1 through 7, both membership states, absent and explicit prices, and a two-item list. The probe counts unique vectors that differ from the original. Two different edits can produce the same behavior on these inputs. More inputs could distinguish them.

A witness is a hand-written fault with its own distinct vector. The comparison checks whether any generated edit produces that vector. The fourteen witnesses reflect a targeted set of faults, chosen with knowledge of the operator catalogs. A tool can match every witness while missing other faults. For example, UniversalMutator produced more distinct changes than the default catalog and fewer than the expanded catalog.

* Muter matched the connector change, ternary swap and missing cart update.
* Swift Mutation Testing matched the boundary shift, connector change, inverted guard, ternary swap, division and surcharge.
* UniversalMutator missed the unconditional fallback, ternary swap, case change and last-offer selection. Its Swift CLI emitted 156 raw files with `--noCheck`. The compiler accepted 67 using the fixture's XCTest calls in the same module. Only those entered the probe.
* mutaswift matched all fourteen. Its survivors still matter. The witness probe uses more inputs than the XCTest suite.

Two additional catalogs worth comparing are [SwiftMutator's operator guide](https://github.com/Joseph-Cursio/SwiftMutator/blob/09216c1641ba8ccdda0c41f50f79768d03a0899f/Docs/mutation_operators.md) and [swift-mutants' operator tables](https://github.com/P4suta/swift-mutants/blob/434ecb71cf392a3f0f1c480f09a2418e944bfd37/Sources/SwiftMutantsDiscover/RuleTables.swift). Neither is included in the measured results.

## Reproduce on macOS

To check the current mutaswift rows, run these commands from the repository root.

```sh
swift build -c release
.build/release/mutaswift --dry-run Benchmarks/Fixture > .build/pricing.json
.build/release/mutaswift --dry-run --exhaustive Benchmarks/Fixture > .build/pricing-wide.json
python3 Benchmarks/compare.py .build/pricing.json
python3 Benchmarks/compare.py .build/pricing-wide.json
python3 Scripts/integration.py
```

To compare tools, use a scratch copy of the Benchmarks directory. Supply an absolute path to a release build of mutaswift and use Python 3.9 or newer. The download script verifies the official archives against SHA-256 digests from the GitHub releases. Only use trusted mutation plans. The probe compiles and executes their Swift code.

```sh
mkdir tools
cp /path/to/mutaswift tools/
(cd tools && sh ../download.sh)
sh plans.sh
python3 campaign.py
python3 -B profile.py
python3 compare.py /path/to/universalmutator
```

The last command is optional. It needs a checkout of the revision above. Run the commands separately. The campaign repeats each CLI five times in rotation on fresh package copies. It times process launch through exit including discovery, cold package builds, tests and JSON writing. It rejects failed commands, inconsistent counts and outcomes outside kills and survivors. The timed commands use four workers where configurable, with coverage enabled in mutaswift, no warm sandbox or cached results for Swift Mutation Testing, and Muter's file coverage filter disabled. Muter configuration generation happens before timing. Its test runs use the generated SwiftPM command. System caches stay warm.

## Historical timing measurements

The baseline binary combined the runner from `0d70aeb` with discovery from `018885c`. It predates the character and numeric literal update in `b938963`. Its SHA-256 was `4f4104ea8454774bfd4b0514e514fe5da8731566bf89abaedcd3f274a9f9db80`.

The machine was an eight-core Apple M3 running macOS 26.7.3 and Apple Swift 6.4.4. Other benchmarks ran concurrently. Load varied substantially. A separate process sample saw `swift-build` in 103/130 mutaswift samples and 83/94 Swift Mutation Testing samples. Muter spent 148/150 samples with a `swift-test` process active. An additional Swift Mutation Testing diagnostic run attributed 9.1 of 9.9 seconds to the schema build.

The commands perform different amounts of work. A cold build is a fixed cost, so dividing the total by the candidate count would reward larger catalogs. Treat this as a comparison of complete Pricing runs. It cannot establish the fastest tool for a shared list of edits or for an application.

| Baseline tool | Seconds in trial order | Median in seconds |
| --- | --- | ---: |
| mutaswift | 14.170, 12.523, 31.590, 13.245, 18.290 | 14.170 |
| Swift Mutation Testing | 8.099, 13.788, 10.339, 9.871, 10.263 | 10.263 |
| Muter | 16.335, 35.118, 21.130, 16.656, 16.344 | 16.656 |

All fifteen runs had the outcome counts in the first table. No invalid, timed-out or uncovered mutants were reported. Both comparisons with mutaswift had overlapping ranges. The baseline speed ranking is inconclusive.

## Optimized runner

The follow-up campaign used release build `09ac975`. The later interruption and CRLF fixes in `2cc90fc` are outside this timing sample. These timings predate the expanded defaults. See the [timing results for the expanded defaults](https://github.com/quality-gates/mutaswift/blob/1b22d7d/Evidence/verification.md) for the change in the default run.

| Tool | Seconds in trial order | Median in seconds |
| --- | --- | ---: |
| mutaswift | 5.242, 5.603, 5.696, 6.073, 4.937 | 5.603 |
| mutaswift with `--exhaustive` | 5.325, 5.930, 6.044, 6.235, 5.825 | 5.930 |
| Swift Mutation Testing | 10.156, 9.783, 11.227, 10.195, 8.567 | 10.156 |
| Muter | 18.308, 17.282, 19.247, 13.358, 17.282 | 17.282 |

All twenty runs matched the outcome counts for those builds. Even the slowest expanded run finished before the fastest competitor run. The two mutaswift ranges overlap. The times include fresh package builds with warm compiler caches and concurrent background work. The order was fixed within each round. This measures one machine, fixture and set of flags.

### Why the build changed

In a separate five-pair trial the default Swift build backend took 18.370, 13.886, 11.300, 11.808 and 14.707 seconds. Switching to the native SwiftPM backend, disabling indexing and sharing compiled modules took 6.496, 4.685, 3.985, 6.320 and 4.627 seconds. Median wall time fell 66.26% from 13.886 to 4.685 seconds. All ten parsed reports were equal, including every edit and outcome. The optimized binary also included the literal parsing change in `b938963`, which did not change the Pricing plan. The backend change landed in `9725533`. The trial measures the combination. A direct swiftc prototype lost package manifest behavior and was discarded.

To compare configurations on a single build, run from the repository root.

```sh
python3 Benchmarks/measure.py .build/release/mutaswift '--jobs 1' '--jobs 4'
python3 Benchmarks/measure.py .build/release/mutaswift '--batch-size 1 --limit 6' '--batch-size 128 --limit 6'
```

### Worker count and batching on the corrected build

| Setting | Seconds in trial order | Median in seconds |
| --- | --- | ---: |
| One worker, 31 edits | 9.074, 9.247, 6.807, 5.709, 6.626 | 6.807 |
| Four workers, 31 edits | 7.854, 6.504, 4.161, 5.634, 5.205 | 5.634 |
| One edit per build, first six | 10.828, 11.458, 11.373, 9.796, 8.621 | 10.828 |
| One batch, first six | 4.551, 4.210, 3.736, 3.568, 3.549 | 3.736 |

Each comparison used five alternating pairs and required identical parsed reports. Four workers won every pair but the ranges overlap. Batching cut median elapsed time by 65.5% for the six-edit subset with no overlap. This checks the benefit of sharing a build. It does not establish an optimal batch size. An earlier exploratory trial was discarded because its executable changed during measurement.
