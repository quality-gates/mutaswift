# mutaswift

**mutaswift is a mutation testing tool for Swift.** It makes small changes to your code and runs your tests to see which changes they catch.

For example, if a bitmask changes from `flags & 3` to `flags & 2` and the tests still pass, mutaswift shows you the file, line and replacement.

mutaswift runs **SwiftPM packages** with XCTest or Swift Testing. You need macOS 14 or later and Xcode 16 or newer with Swift 6. Standalone Xcode projects are unsupported. Linux is unverified.

## Install with Homebrew

Homebrew builds mutaswift from source using your selected Xcode toolchain.

```sh
brew install quality-gates/tap/mutaswift
mutaswift --version
```

If Homebrew asks you to trust the formula, run `brew trust --formula quality-gates/tap/mutaswift` and repeat the install. After switching Xcode versions, run `brew reinstall quality-gates/tap/mutaswift` if the SwiftSyntax libraries no longer match.

From a Swift package directory, run `mutaswift --coverage --quiet`. Only test packages you trust. Their manifests, plugins and tests run with your account’s permissions.

## Try it on a sample package

Clone the example into a new directory. If you installed with Homebrew, the following commands use that installation. Otherwise they build the CLI from the checkout.

```sh
git clone --branch v0.1.2 --depth 1 https://github.com/quality-gates/mutaswift.git
cd mutaswift
if command -v mutaswift >/dev/null; then
    M=mutaswift
else
    swift build -c release
    M="$PWD/.build/release/mutaswift"
fi
"$M" --coverage --quiet Benchmarks/Fixture
```

The bundled [Pricing package](Benchmarks/Fixture) produces this report.

```text
Sources/Pricing/Pricing.swift:6:19 survived integer.increment → "1"
Sources/Pricing/Pricing.swift:21:20 survived integer.decrement → "2"
31 total, 29 killed, 2 survived, 0 uncovered, 0 invalid, 0 timed out
MSI 93.55%, covered MSI 93.55%
```

A **mutant** is one change to the source. A test that fails because of the change **kills** that mutant. If the tests pass, it **survives**.

Look at [line 21](Benchmarks/Fixture/Sources/Pricing/Pricing.swift#L21). The [test](Benchmarks/Fixture/Tests/PricingTests/PricingTests.swift) passes in `6`. Both `6 & 3` and `6 & 2` give `2`. Add this assertion to `testOffer()` and rerun the last command. The second survivor disappears because only the original mask keeps the low bit.

```swift
XCTAssertEqual(priority(flags: 1), 1)
```

## Check your own package

Keep the same shell and set `P` to the directory containing your package’s `Package.swift`. Start with a passing suite. The first command below lists proposed edits without running the package. The second runs the tests and prints survivors and totals.

```sh
P=/path/to/your/package
"$M" --dry-run "$P"
"$M" --coverage --quiet "$P"
```

| Task | Options to add |
| --- | --- |
| Check one target directory | `--include Sources/MyLibrary/` |
| Check tracked changes since the merge base with main | `--git-diff-lines --git-diff-base main` |
| Add control flow, optionals, calls, closures, properties and concurrency edits | `--extended` |
| Preview only the new edits | `--dry-run --extended --enable 'extended.*'` |
| Try more comparisons, arithmetic, bitwise operations and integer constants | `--exhaustive` |
| Focus on integer literals | `--enable 'integer.*'` |
| Skip a directory or operator | `--exclude Sources/Generated/` or `--disable comparison` |
| Run tests that share files or ports sequentially | `--jobs 1` |

Path filters match package-relative prefixes. Git mode selects edits whose first line changed. The default base is `origin/HEAD`, falling back to `master`. Run `"$M" --help` for all options.

### Replay a survivor

Use `"$M" --coverage --json "$P"` to get the ID at `results[].mutation.id`. Each record also includes the outcome, relative path, one-based line and column, half-open UTF-8 byte range, replacement and operator kind.

Copy the ID into `"$M" --coverage --run-mutant-id 'ID' "$P"`. Repeat `--run-mutant-id` for distinct IDs. Results follow discovery order. Use the same catalog flags, including `--extended` or `--exhaustive` if applicable. IDs include offsets and can change when source moves.

Some edits behave exactly like the original. Inspect the replacement before adding a test. To suppress one kind, place `// mutator-disable-next-line integer.*` directly above the expression. Omitting the pattern suppresses all edits on the next line.

## Set a CI policy

```sh
"$M" --coverage --min-msi 60 --min-covered-msi 80 --json "$P"
```

The **mutation score indicator (MSI)** is the percentage of selected mutants killed. Covered MSI excludes edits that never ran. Both scores count invalid edits and timeouts in the denominator. JSON expresses scores as fractions. Thresholds use percentages. Covered MSI is zero without tracing. A positive covered threshold or `--per-test` enables tracing.

* To reject every survivor, use `--fail-on-escaped`.
* To reject only new survivors, save a snapshot with `--update-baseline --baseline known.json`. Check later runs with `--baseline known.json`. Matching includes the original source and location. Each update replaces the snapshot, so use the same scope.
* Use `--logger-github` in text mode for GitHub annotations. `--logger-gitlab` writes `mutaswift-gitlab.json` and `--logger-summary-json` writes `mutaswift-summary.json` in the package root. Reports and snapshots can contain source code.

Exit code `0` means success. Code `3` means a usage or execution error. Code `4` means a failed gate or an empty selection. Use `--ignore-msi-with-no-mutations` for empty diffs.

## How it works

SwiftSyntax parses non-hidden Swift files under `Sources`. The default catalog covers comparisons, short-circuit logic, optional fallback, arithmetic, overflow, bitwise operations, shifts, assignments, unary operators, conditions, ternaries, loop predicates, optional try, literals, collections, case conversion, extrema and call removal.

1. mutaswift copies the package into a temporary directory, excluding hidden top-level entries such as `.build` and `.git`. It checks the unchanged suite.
2. It compiles up to 128 edits together and runs the suite with every edit inactive. Coverage tracing records which expressions ran. If compilation or the inactive suite fails, mutaswift splits the batch to isolate invalid edits.
3. Each test process activates one edit. With tracing enabled, unexecuted edits are marked uncovered and skipped. Test failures and recognized crash signals count as kills. A launcher failure without evidence of execution aborts the run.

With `--extended`, mutaswift batches selected expression edits. It builds other edits individually, including statement deletions and changes to declarations. It also retries extended expressions individually if instrumentation fails in isolation. Individual builds run the full suite without tracing, even with `--per-test`. These results count toward covered MSI even if tests never reach the edit. Use a small selection first on large packages.

Four workers share the scratch package by default. The timeout is ten seconds per test command. Use `--batch-size 1` to investigate compiler issues or interactions between edits.

### Compatibility and limits

* The build uses the toolchain’s SwiftSyntax, SwiftOperators and SwiftParser libraries. Set `SWIFT_HOST_LIB` to their directory if needed. The macOS runner uses SwiftPM’s deprecated native backend and caches compiler modules under `~/Library/Caches/mutaswift`. Tested with Apple Swift 6.4.4 on macOS 26.7.3.
* On macOS, conventional XCTest packages run directly through XCTest. With one bundle, `--per-test` profiles individual cases and falls back to the suite when a mapping is unavailable. Prefer full suites for order-dependent tests. A literal `import Testing` under `Tests` selects the SwiftPM test runner. Custom imports or layouts can evade detection.
* Hidden inputs, sibling dependencies and custom target paths may require changes. Discovery does not resolve target membership or conditional compilation. Overloads and type inference can invalidate edits. Passing inactive tests cannot prove semantic equivalence.
* mutaswift ports the [mutago](https://github.com/quality-gates/mutago) workflow to SwiftPM. Custom test commands, YAML configuration and some mutago flags are outside this release.

## Verify the tool

From a clean checkout on macOS, use Xcode, Git and Python 3.9+ with assertions enabled.

* `make uat` exercises disposable packages, including a mixed XCTest and Swift Testing suite. It checks invalid inputs, Git selection, batch recovery, timeouts, baselines, reporting and CI gates. It also compares all 78 Pricing outcomes (both catalog flags enabled) with separate SwiftPM builds of the actual edits and runs the extended survey through SwiftPM.
* `make verify` runs the unit tests, integration checks, [messwift](https://github.com/quality-gates/messwift) and mutation testing on mutaswift itself. Build messwift in a sibling checkout or set `MESSWIFT` to the executable path.

See the [production scores](Evidence/verification.md) and [tool comparison](Benchmarks/comparison.md). The comparison measures one sample package on one machine.

The [Swift mutation inventory](Benchmarks/gaps.md) shows 178 examples that change observable behavior. Use `--extended` to generate them. You can combine it with `--exhaustive`. Neither flag changes the default catalog for other runs. In [16 further examples](Benchmarks/areas.md), three edits matched and 13 remain open. Equivalent edits are still possible in your package.

## License

mutaswift is available under the [MIT License](LICENSE).
