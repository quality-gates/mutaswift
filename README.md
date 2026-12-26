# mutaswift

Find gaps in a Swift package's tests by changing one expression at a time. A surviving edit points to a behavior worth checking. Some changes are equivalent, so inspect the replacement before adding a test.

## First run

Use Swift 6 with the matching toolchain host libraries. Tested on macOS 26.7.3 with Apple Swift 6.4.4 and Xcode's XCTest runner. The package targets macOS 14 or later. Set `SWIFT_HOST_LIB` if the SwiftSyntax, SwiftOperators and SwiftParser modules live elsewhere. Linux remains unverified.

```sh
swift build -c release
M="$PWD/.build/release/mutaswift"
"$M" --coverage --quiet Benchmarks/Fixture
"$M" --exhaustive --dry-run Benchmarks/Fixture
"$M" --coverage --min-msi 60 --min-covered-msi 80 --json .
```

On the bundled Pricing fixture, the first run should report 29 kills and two survivors. Use `--help` for all options. Run only trusted packages. The manifest, plugins and tests execute with your account's permissions.

## Investigate a survivor

1. Run `"$M" --coverage --json /path/to/package`. Each result contains an outcome, relative path, one-based line and column, half-open UTF-8 byte range, replacement, kind and ID.
2. Pass the JSON mutation ID to `--run-mutant-id` on the same checkout with the same catalog. IDs include offsets and can change when code moves.
3. Add an assertion that distinguishes the replacement from the original, then replay. If an edit is equivalent, suppress its kind directly above the expression with a comment such as `// mutator-disable-next-line integer.*`. Omitting kinds suppresses the entire next line.

Use `--include Sources/MyLibrary`, `--exclude`, `--enable 'integer.*'` and `--disable` to narrow the plan. Git mode selects edits starting on tracked lines added or modified since the merge base. Specify the base explicitly in local repositories, for example `--git-diff-lines --git-diff-base main`. The fallback is origin/HEAD and then master.

## CI policy

* MSI divides kills by every selected edit. Covered MSI removes only unexecuted edits from that denominator. Both retain invalid edits and timeouts. JSON scores are fractions and thresholds use percentages. Covered MSI is zero without tracing. A positive covered threshold or `--per-test` enables tracing.
* `--fail-on-escaped` rejects survivors. Save current survivors with `--update-baseline --baseline known.json` and check subsequent runs with `--baseline known.json`. Matching includes source text and location. Use the same scope on updates since each update replaces the snapshot.
* `--logger-github` annotates survivors in text mode. `--logger-gitlab` and `--logger-summary-json` write mutaswift-gitlab.json and mutaswift-summary.json in the package root. Reports and baselines may contain source code.
* Exit 0 means success, 3 means a usage or execution error and 4 means a failed gate or empty run. Use `--ignore-msi-with-no-mutations` for empty diffs.

## Execution model

SwiftSyntax parses non-hidden Swift files under Sources and folds standard operators. The catalog includes comparisons, shortcut logic, optional fallback, arithmetic, overflow, bitwise operations, shifts, assignments, unary operators, conditions, ternaries, loop predicates, optional try, literals, collections, case conversion, extrema and call removal. `--exhaustive` adds alternatives for comparisons, arithmetic, bitwise operations and integer constants. It still uses syntax and cannot enumerate every semantic fault.

A temporary copy excludes hidden top-level entries, including .build and .git. The runner checks the unchanged suite, compiles up to 128 edits together and checks the inactive version. Each test process activates one edit. A failed build or inactive suite triggers recursive splitting until the offending edit can be recorded as invalid. Tracing records evaluated expressions in the inactive run. Uncovered edits skip execution. Test failures and recognized crash signals count as kills. A launcher failure without evidence of execution aborts the run.

The default is four workers with a ten-second timeout per test command. Use `--jobs 1` for tests that share files, ports or external state. Workers share a scratch package. Use `--batch-size 1` to diagnose interactions or compiler difficulty. macOS builds use SwiftPM's native backend and reuse modules under ~/Library/Caches/mutaswift. This backend is deprecated and requires a toolchain that still supports it.

On macOS a conventional XCTest package runs its test bundles directly. `--per-test` profiles individual cases in a single bundle and falls back to the suite when a mapping is unavailable. Prefer full suites for order-dependent tests. A literal `import Testing` in Tests selects SwiftPM's test runner. Custom imports and layouts can evade detection.

This is a SwiftPM port of mutago's mutation workflow. It does not implement Xcode projects, custom test commands, YAML configuration or every mutago flag. Hidden inputs, sibling dependencies and packages with custom target paths may require adaptation. Source discovery does not resolve target membership or conditional compilation. Overloads, type inference and compiler restrictions can invalidate edits. Inactive checks cannot prove semantic equivalence.

## Verification

Run `make verify` with Python 3.9+ and a sibling messwift release build, or set `MESSWIFT` to its path. See the [production report](Evidence/verification.md) and the [reproducible tool comparison](Benchmarks/comparison.md).

### Acceptance and negative tests

Run `make uat` on macOS with Xcode, Git and Python 3.9+ with assertions enabled. This builds the release CLI and exercises disposable packages, including a mixed XCTest and Swift Testing suite. The checks cover invalid inputs, Git selection, invalid edits in a batch, timeouts, baseline preservation, reporting and policy exits.

The final check applies each of the 58 expanded Pricing edits to a fresh copy of the original source bytes, rebuilds the package incrementally and runs all four XCTest cases without instrumentation. It compares each verdict to the batched result. This checks the edits the tool proposes on Pricing. It cannot detect a missing operator or validate other packages.
