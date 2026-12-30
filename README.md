# mutaswift

**mutaswift is a mutation testing tool for Swift.** It makes small changes to your code and runs your tests to see which changes they catch.

For example, if a bitmask changes from `flags & 3` to `flags & 2` and the tests still pass, mutaswift shows you the file, line and replacement.

Use mutaswift on a **Swift package** or an **Xcode project or workspace**, including an [iOS app](#test-an-ios-app). You need macOS 14 or later and Xcode 16 or newer with Swift 6. Linux is unverified.

For Xcode support, [build from main](#try-it-on-a-sample-package). The Homebrew release supports SwiftPM only.

## Install with Homebrew

Homebrew builds mutaswift from source using your selected Xcode toolchain.

```sh
brew install quality-gates/tap/mutaswift
mutaswift --version
```

If Homebrew asks you to trust the formula, run `brew trust --formula quality-gates/tap/mutaswift` and repeat the install. After switching Xcode versions, run `brew reinstall quality-gates/tap/mutaswift` if the SwiftSyntax libraries no longer match.

From a Swift package directory, run `mutaswift --coverage --quiet`. Only test packages you trust. Their manifests, plugins and tests run with your account’s permissions.

## Try it on a sample package

These examples use the default rules on `main`. The Homebrew release may have fewer rules. Build the CLI from the same checkout as the sample package.

```sh
git clone --depth 1 https://github.com/quality-gates/mutaswift.git
cd mutaswift
swift build -c release
M="$PWD/.build/release/mutaswift"
"$M" --coverage --quiet Benchmarks/Fixture
```

Look for these survivors above the summary for the [Pricing package](Benchmarks/Fixture).

```text
Sources/Pricing/Pricing.swift:6:19 survived integer.increment → "1"
Sources/Pricing/Pricing.swift:21:20 survived integer.decrement → "2"
```

A **mutant** is one change to the source. A test that fails because of the change **kills** that mutant. If the tests pass, it **survives**.

Look at [line 21](Benchmarks/Fixture/Sources/Pricing/Pricing.swift#L21). The [test](Benchmarks/Fixture/Tests/PricingTests/PricingTests.swift) passes in `6`. Both `6 & 3` and `6 & 2` give `2`. Add this assertion to `testOffer()` and rerun the last command. The second survivor disappears because only the original mask keeps the low bit.

```swift
XCTAssertEqual(priority(flags: 1), 1)
```

## Test an iOS app

Keep the shell where you built `$M`. Choose a directory that contains your app, tests and local dependencies. For example, if `Shop.xcodeproj` and the `Shop` source folder sit side by side, set `APP` to their parent.

```sh
APP=/path/to/Shop
xcodebuild -list -project "$APP/Shop.xcodeproj"
xcrun simctl list devices available
```

Pick a scheme that runs your tests and collects coverage for the app. Use a disposable simulator because Xcode installs and runs the app there. Only run projects you trust. Build scripts and tests run with your permissions.

```sh
"$M" --project Shop.xcodeproj --scheme Shop \
  --destination 'platform=iOS Simulator,name=iPhone 17' \
  --source-root Shop --coverage --limit 5 "$APP"
```

Replace the scheme and device name with yours. If you open a workspace in Xcode, replace `--project Shop.xcodeproj` with `--workspace Shop.xcworkspace`. Use `--test-plan UnitTests` or `--configuration Debug` to select a test plan or build configuration. For a Mac target, use `--destination 'platform=macOS'`.

Project, workspace and source paths are relative to `$APP`. Repeat `--source-root` for shared code. Without it, discovery skips common test, build and dependency folders. Add `--dry-run` to preview edits without building. The preview can include files outside the selected scheme.

mutaswift copies the project to a temporary directory and runs `xcodebuild test` with code coverage enabled. It selects Swift files from the coverage report for targets other than test bundles. With `--coverage`, it skips edits on lines with zero executions. It runs edits when the line count is unknown. Line coverage cannot distinguish two expressions on the same line.

Each edit gets a separate build and test run with shared DerivedData. Allow 300 seconds per invocation by default, or set `--timeout`. The options `--jobs`, `--batch-size` and `--per-test` apply only to SwiftPM.

The copy excludes hidden top-level entries, `build` and `DerivedData`. Projects that need files outside the copy, use absolute source references or regenerate sources during the build may need changes. A passing run only describes the selected destination and configuration.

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
| Try additional edits to declarations, control flow, closures and concurrency | `--extended` |
| Preview changes to collection insertion order | `--dry-run --enable extended.prepend` |
| Use the default rule set from v0.1.2 | `--disable 'extended.*'` |
| Try more comparisons, arithmetic, bitwise operations and integer constants | `--exhaustive` |
| Focus on integer literals | `--enable 'integer.*'` |
| Skip a directory or operator | `--exclude Sources/Generated/` or `--disable comparison` |
| Run tests that share files or ports sequentially | `--jobs 1` |

The default rules can replace `cart.append(item)` with `cart.insert(item, at: 0)`. A test that checks only `cart.contains(item)` misses the change. Start with `["milk"]`, add `"tea"` and assert the full order with `XCTAssertEqual(cart, ["milk", "tea"])`.

Some default rules keep their original `extended.` names so existing filters and replay IDs still work. The prefix alone does not tell you whether you need `--extended`. Use `--dry-run` to see what applies to your code.

Browse [Swift mutation examples](Benchmarks/gaps.md) by language feature or check [which edits mutaswift can generate](Benchmarks/areas.md). You can combine `--extended` and `--exhaustive`.

For a custom SwiftPM target layout, use `--source-root Features` to replace the default `Sources` directory. Repeat the option for each production folder. Path filters match root-relative prefixes. Git mode selects edits whose first line changed. The default base is `origin/HEAD`, falling back to `master`. Run `"$M" --help` for all options.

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
* Use `--logger-github` in text mode for GitHub annotations. `--logger-gitlab` writes `mutaswift-gitlab.json` and `--logger-summary-json` writes `mutaswift-summary.json` in the project root. Reports and snapshots can contain source code.

Exit code `0` means success. Code `3` means a usage or execution error. Code `4` means a failed gate or an empty selection. Use `--ignore-msi-with-no-mutations` for empty diffs.

## How SwiftPM runs work

By default, SwiftSyntax parses non-hidden Swift files under `Sources`. The default rules check boundary conditions, arithmetic, optionals, collection order, filters and error handling. They also change Swift API calls, such as the rounding rule in `rounded(.toNearestOrEven)` or the component in `calendar.component(.month, from: date)`.

1. mutaswift copies the package into a temporary directory, excluding hidden top-level entries such as `.build` and `.git`. It checks the unchanged suite.
2. It compiles up to 128 edits together and runs the suite with every edit inactive. Coverage tracing records which expressions ran. If compilation or the inactive suite fails, mutaswift splits the batch to isolate invalid edits.
3. Each test process activates one edit. With tracing enabled, unexecuted edits are marked uncovered and skipped. Test failures and recognized crash signals count as kills. A launcher failure without evidence of execution aborts the run.

Some changes need individual builds, including the removal of a `defer` block and changes to declarations. mutaswift also retries `extended.*` expressions individually if instrumentation fails in isolation. Individual builds run the full suite without tracing, even with `--per-test`. These results count toward covered MSI even if tests never reach the edit. Use a small selection first on large packages.

Four workers share the scratch package by default, so up to four copies of your suite run at once. This includes Swift Testing suites. If your tests share files or ports, use `--jobs 1`; otherwise they can fail for reasons unrelated to the edit and count as kills. The timeout is ten seconds per test command.

Edits compiled together can affect each other. For example, an edit that spans several lines can shift `#line` for the code below it. Use `--batch-size 1` to investigate compiler issues or interactions between edits.

### Compatibility and limits

* The build uses the toolchain’s SwiftSyntax, SwiftOperators and SwiftParser libraries. Set `SWIFT_HOST_LIB` to their directory if needed. The macOS runner uses SwiftPM’s deprecated native backend and caches compiler modules under `~/Library/Caches/mutaswift`. Tested with Apple Swift 6.4.4 on macOS 26.7.3.
* On macOS, conventional XCTest packages run directly through XCTest. With one bundle, `--per-test` profiles individual cases and falls back to the suite when a mapping is unavailable. Prefer full suites for order-dependent tests. A literal `import Testing` under `Tests` selects the SwiftPM test runner. Custom imports or layouts can evade detection.
* Hidden inputs, sibling dependencies and custom target paths may require changes. Discovery does not resolve target membership or conditional compilation. Overloads and type inference can invalidate edits. For example, the insertion rule uses an integer index, which works for arrays but fails to compile for strings. Passing inactive tests cannot prove semantic equivalence.
* mutaswift ports the [mutago](https://github.com/quality-gates/mutago) workflow to SwiftPM. Custom test commands, YAML configuration and some mutago flags are outside this release.

## Verify the tool

From a clean checkout on macOS, use Xcode, Git and Python 3.9+ with assertions enabled.

* `make uat-xcode` runs hosted XCTest cases in an iOS app through a project and workspace. It also runs Swift Testing on a macOS framework. Install XcodeGen with `brew install xcodegen`. The default simulator is iPhone 17. To use another, run `DESTINATION='platform=iOS Simulator,id=YOUR-UDID' make uat-xcode`.
* `make uat` exercises disposable packages, including a mixed XCTest and Swift Testing suite. It checks invalid inputs, Git selection, batch recovery, timeouts, baselines, reporting and CI gates. It runs default and opt-in examples through SwiftPM and checks the Pricing results against separate builds of each edit.
* `make verify` runs the unit tests, integration checks, [messwift](https://github.com/quality-gates/messwift) and mutation testing on mutaswift itself. Build messwift in a sibling checkout or set `MESSWIFT` to the executable path.

See the [production scores](Evidence/verification.md) and [tool comparison](Benchmarks/comparison.md). The comparison measures one sample package on one machine.

## License

mutaswift is available under the [MIT License](LICENSE).
