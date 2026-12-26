# Which Swift edits can mutaswift generate?

Use this table to check whether mutaswift can make a specific change. For example, it can remove a leading regex anchor, but it missed the change to the rounding rule shown below.

Each row shows the return value before and after the edit. The last column names the rule that produced the exact change. **Missing** means no single edit produced that source text. Other edits may change the same behavior.

These results use mutaswift 0.1.2 with `--extended --exhaustive` and Apple Swift 6.4.4 on macOS arm64. See [Swift mutation examples](gaps.md) for more edits you can try.

| Area | Edit | Original → mutant | Discovery |
| --- | --- | --- | --- |
| Numbers | Round 2.5 away from zero on ties instead of to even | 2 → 3 | Missing |
| Operators | Group addition before multiplication | 14 → 20 | Missing |
| Branches | Widen `.some(2)` to `.some(_)` | 9 → 8 | Missing |
| Iteration | Remove the outer loop label from a break | 1 → 3 | Missing |
| Flow and effects | Reverse two defer blocks | 10 → 7 | Missing |
| Error propagation | Throw a different case of a typed error | 1 → 2 | Missing |
| Types | Replace `.some(nil)` with outer nil | 1 → 0 | Missing |
| Value and reference semantics | Omit a deinitializer callback | 1 → 0 | `extended.remove` |
| Properties | Read the current value in place of `oldValue` | 1 → 4 | Missing |
| Sequences | Align the second zip input by removing `.dropFirst()` | 16 → 32 | Missing |
| Strings and patterns | Remove a leading regex anchor | 0 → 1 | `extended.anchor` |
| Serialization | Encode a 16-bit integer in big-endian order | 1 → 256 | Missing |
| Foundation | Read the year in place of the month at the Unix epoch in UTC | 1 → 1970 | Missing |
| Concurrency | Detach a task so it loses an inherited task-local value | 7 → 1 | Missing |
| UI and reactive code | Drop a synchronous Combine subscription | 10 → 6 | `extended.remove` |
| Build and declarations | Change the target check from macOS to Linux | 1 → 0 | Missing |

## Reproduce the results

From the root of the mutaswift checkout on macOS with Xcode and Python 3.9 or later, run

```sh
swift build -c release
python3 Benchmarks/areas.py
```

The script accepts an optional CLI path. It checks a Boolean control, applies each reported edit at its UTF-8 offsets and compares the complete file. It compiles both variants in Swift 6 mode and checks each return value against its expected result across repeated runs. The Combine example exercises synchronous delivery only. The target check covers a macOS build only.

## Adding a mutation rule

Start with rounding rules, byte order and calendar components. Their replacements preserve the expected type for these APIs. Check overloads and bindings before changing patterns, observers or collection methods. Bound loop execution and isolate task and build changes in separate runs.
