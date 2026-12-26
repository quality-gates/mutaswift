# Which Swift edits can mutaswift generate?

Does your test distinguish ties rounded to even from ties rounded away from zero? Try `2.5`. The default rounding edit changes the result from `2` to `3`.

Each row shows one example. **Default** means mutaswift generates the exact edit without flags. **Opt-in** requires `--extended` here. **Missing** means even `--extended --exhaustive` did not produce that source text. Other edits may change the same behavior.

These results use the [verified build](../Evidence/verification.md) on macOS arm64. See [Swift mutation examples](gaps.md) for more edits.

| Area | Edit | Original → mutant | Discovery |
| --- | --- | --- | --- |
| Numbers | Round 2.5 away from zero on ties instead of to even | 2 → 3 | Default `extended.rounding` |
| Operators | Group addition before multiplication | 14 → 20 | Default `extended.precedence` |
| Branches | Widen `.some(2)` to `.some(_)` | 9 → 8 | Default `extended.pattern.widen` |
| Iteration | Remove the outer loop label from a break | 1 → 3 | Default `extended.break.label` |
| Flow and effects | Reverse two defer blocks | 10 → 7 | Default `extended.defer.order` |
| Error propagation | Throw a different case of a typed error | 1 → 2 | Default `extended.typed.error` |
| Types | Replace `.some(nil)` with outer nil | 1 → 0 | Default `extended.nested.none` |
| Value and reference semantics | Omit a deinitializer callback | 1 → 0 | Opt-in `extended.remove` |
| Properties | Read the current value in place of `oldValue` | 1 → 4 | Default `extended.observer.current` |
| Sequences | Align the second zip input by removing `.dropFirst()` | 16 → 32 | Default `extended.zip` |
| Strings and patterns | Remove a leading regex anchor | 0 → 1 | Default `extended.anchor` |
| Serialization | Encode a 16-bit integer in big-endian order | 1 → 256 | Default `extended.endian` |
| Foundation | Read the year in place of the month at the Unix epoch in UTC | 1 → 1970 | Default `extended.calendar` |
| Concurrency | Detach a task so it loses an inherited task-local value | 7 → 1 | Missing |
| UI and reactive code | Drop a synchronous Combine subscription | 10 → 6 | Opt-in `extended.remove` |
| Build and declarations | Change the target check from macOS to Linux | 1 → 0 | Missing |

## Reproduce the results

From the root of the mutaswift checkout on macOS with Xcode and Python 3.9 or later, run

```sh
swift build -c release
python3 Benchmarks/areas.py --execute
```

With `--execute`, the script also runs XCTest against the default edits. It checks a Boolean control, applies each reported edit at its UTF-8 offsets and compares the complete file. It compiles both variants in Swift 6 mode and checks each return value against its expected result across repeated runs. The Combine example exercises synchronous delivery only. The target check covers a macOS build only.

## Adding a mutation rule

Check overloads and bindings before changing patterns, observers or collection methods. Bound loop execution and isolate task and build changes in separate runs.
