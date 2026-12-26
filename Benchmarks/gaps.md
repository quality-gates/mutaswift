# Swift mutation examples

Suppose a function returns `units >= 3 && member`. If you test only large orders, the tests may still pass when the first comparison always returns `true`. Try a member who orders two units and check that the function returns `false`.

To preview edits without running tests, use the bundled [Pricing package](Fixture). From the root of a [mutaswift checkout](../README.md#try-it-on-a-sample-package) on macOS with Xcode installed, run

```sh
swift build -c release
.build/release/mutaswift --dry-run --enable extended.comparison.true Benchmarks/Fixture
```

Look for `extended.comparison.true` in the JSON output. It replaces `units >= 3` with `true` in [Pricing.swift](Fixture/Sources/Pricing/Pricing.swift#L2). To preview edits in your own package, replace `Benchmarks/Fixture` with the directory containing your `Package.swift`.

**Default** marks edits you get without flags. Add `--extended` for the other examples. For instance, that flag lets mutaswift replace `a && b` with `a != b`. When both inputs are true, only the original expression returns true.

The examples below mark the original fragment with `« »` and show its replacement after the arrow. `∅` means delete the fragment. An edit that changes the result here may leave your package’s behavior unchanged.

## Browse by Swift feature

* [Operators and values](#operators-and-values)
* [Ranges and control flow](#ranges-and-control-flow)
* [Optionals, casts and errors](#optionals-casts-and-errors)
* [Calls, closures and data flow](#calls-closures-and-data-flow)
* [Collections and sequences](#collections-and-sequences)
* [Text, Unicode and Foundation](#text-unicode-and-foundation)
* [Dispatch, lifetime and structured data](#dispatch-lifetime-and-structured-data)
* [Concurrency](#concurrency)

## Operators and values

- `return «3 < 4»` → `false` **Default**
- `return «3 == 4»` → `true` **Default**
- `let a = true; return «a»` → `!a`
- `let a = true, b = true; return a «&&» b` → `!=`
- `let a = true, b = false; return a «||» b` → `==`
- `return «9 - 4»` → `4 - 9` **Default**
- `return «9 / 4»` → `4 / 9` **Default**
- `return «9 % 4»` → `4 % 9` **Default**
- `return «9 + 4»` → `9` **Default**
- `return «9 * 4»` → `4` **Default**
- `return «8»` → `-8` **Default**
- `return «6»` → `~6`
- `return «9»` → `Int.max`
- `return «7»` → `Int.min`
- `return «2.75»` → `0.0` **Default**
- `return «2.75»` → `2.75.nextUp` **Default**
- `return «2.75»` → `2.75.nextDown` **Default**
- `return «2.75»` → `Double.infinity`
- `return «2.75»` → `Double.nan`
- `return 2.75.rounded(«.down»)` → `.up` **Default**
- `return «Int(2.75)»` → `Int(2.75.rounded())`
- `return Int8(«clamping»: 260)` → `truncatingIfNeeded` **Default**
- `return 3 «&+» 4` → `&*`
- `return 7 «&-» 2` → `&*`
- `return 7 «&*» 2` → `&-`
- `return 1 «<<» 65` → `&<<` **Default**
- `return 8 «>>» 65` → `&>>` **Default**
- `var x = 6; x «&+=» 2; return x` → `&-=` **Default**
- `var x = 6; x «&-=» 2; return x` → `&*=` **Default**
- `var x = 6; x «&*=» 2; return x` → `&+=` **Default**
- `var x = 6; x «&<<=» 2; return x` → `&>>=` **Default**
- `var x = 6; x «&>>=» 2; return x` → `&<<=` **Default**
- `var x = 6; x «+=» 2; return x` → `*=`
- `var x = 6; x «*=» 2; return x` → `%=`
- `var x = 6; x «|=» 2; return x` → `^=`
- `var x = 6; «x = 8»; return x` → `()`
- `var x = 6; «x += 8»; return x` → `()` **Default**
- `var x = 6; x «=» 8; return x` → `+=`

## Ranges and control flow

- `return Array(2«...»4)` → `..<` **Default**
- `return Array(2«..<»4)` → `...` **Default**
- `return Array([2,3,4][«...1»])` → `..<1` **Default**
- `return Array(stride(from: 1, «through»: 5, by: 2))` → `to` **Default**
- `return Array(stride(from: 1, to: 5, by: «2»))` → `-2` **Default**
- `var x = 0; for i in «[1,2]» { x += i }; return x` → `[Int]()`
- `var x = 0; for i in «[1,2]» { x = i }; return x` → `[1,2].reversed()`
- `var x = 0; for i in «[1,2]» { x += i }; return x` → `[1,2].prefix(1)` **Default**
- `var x = 0; for i in [1,2] where «i > 1» { x += i }; return x` → `true` **Default**
- `var x = 0; for i in [1,2] { if i == 1 { «continue» }; x += i }; return x` → `break` **Default**
- `var x = 0; for i in [1,2] { x += i; «break» }; return x` → `()`
- `var x = 0; «while» x < 2 { x += 1 }; return x` → `if`
- `var x = 0; «repeat { x += 1 } while x > 1»; return x` → `while x > 1 { x += 1 }`
- `var x = 0; do { «defer { x += 2 }»; x += 1 }; return x` → `()` **Default**
- `var x = 0; do { «defer { x *= 2 }»; x += 1 }; return x` → `x *= 2`
- `let x = 3; if «x > 2» { return 8 }; return 9` → `!(x > 2)`
- `let x = 3; guard «x < 2» else { return 8 }; return 9` → `!(x < 2)`
- `let x = 3; if x > 2«, x < 3» { return 8 }; return 9` → `∅`
- `let x = 3; let y = if x > 2 { «8 } else { 9» }; return y` → `9 } else { 8`
- `let x = 3; switch x { case «3»: return 8; default: return 9 }` → `4`
- `let x = 3; switch x { «case 3: return 8; »default: return 9 }` → `∅`
- `let x = 3; switch x { case 3: «return 8»; default: return 9 }` → `fallthrough`
- `let x = 3; switch x { case «1...3»: return 8; default: return 9 }` → `1..<3`
- `let x = 3; if case «3» = x { return 8 }; return 9` → `4`

## Optionals, casts and errors

- `let x: Int? = 2; return «x» as Any` → `Optional<Int>.none`
- `let x: Int? = nil; return «x» as Any` → `Optional.some(3)`
- `let x: Int? = 2; if let y = «x» { return y }; return 7` → `Optional<Int>.none` **Default**
- `let x: Int? = 2; guard let y = «x» else { return 7 }; return y` → `Optional<Int>.none` **Default**
- `let x: String? = "abc"; return «x»?.count as Any` → `Optional<String>.none`
- `let x: Int? = nil; return «x ?? 9» as Any` → `x`
- `let x: Int? = 2; return «x!»` → `(x ?? 0) + 1`
- `let x: Int? = 2; return x.map { «$0 * 3» } as Any` → `$0` **Default**
- `let x: Int? = 2; return x.flatMap { value in «Optional(value)» } as Int? as Any` → `nil`
- `let x: Any = 2; return x is «Int»` → `String`
- `let x: Any = 2; return x as? «Int» as Any` → `String`
- `enum E: Error { case bad }; func g() throws -> Int { «throw E.bad» }; return (try? g()) as Any` → `return 2`
- `enum E: Error { case bad }; do { throw E.bad } catch { return «2» }` → `7`
- `enum E: Error { case bad }; let x: Result<Int,E> = «.success(2)»; return (try? x.get()) as Any` → `.failure(.bad)` **Default**
- `enum E: Error { case bad }; let x: Result<Int,E> = .success(2); return try! x.map { «$0 + 3» }.get()` → `$0` **Default**
- `enum E: Error { case bad }; func g() throws -> Int { throw E.bad }; return «(try? g()) ?? 7»` → `2`

## Calls, closures and data flow

- `func g(_ x: Int, _ y: Int) -> Int { x-y }; return g(«3, 7»)` → `7, 3`
- `func g(_ x: Int = 2) -> Int { x }; return g(«7»)` → `∅`
- `func g(_ x: Int = «2») -> Int { x }; return g()` → `8`
- `func g(_ x: Int) -> Int { «x + 3» }; return g(2)` → `0`
- `func g(_ x: Int) -> Int { x + 3 }; return «g(2)»` → `2`
- `var x = 2; func g() { x += 3 }; «g()»; return x` → `()`
- `var x = 2; func g() { x += 3 }; «g()»; return x` → `g(); g()`
- `var x = 2, y = 3; «swap(&x, &y)»; return x` → `()`
- `let x = 2, y = 3; return «x»` → `y`
- `let x = (2,3); return x.«0»` → `1`
- `let x = (2,3); return («x.0, x.1»)` → `x.1, x.0`
- `struct P { let x,y: Int }; return P(x: «2, y: 3»).x` → `3, y: 2`
- `struct P { let x,y: Int }; let p = P(x: 2,y: 3); return p.«x»` → `y`
- `struct P { let x,y: Int }; return [P(x: 2,y: 3)].map(\.«x»)` → `y`
- `enum E { case a,b }; let x: E = «.a»; return x == .a` → `.b`
- `enum E: Int { case a = «2» }; return E.a.rawValue` → `3`
- `let f: (Int,Int) -> Int = { «$0 - $1» }; return f(2,3)` → `$1 - $0` **Default**
- `var x = 2; let f = { «[x] in »x }; x = 4; return f()` → `∅`
- `var x = 2; let f = { x += 1 }; «f()»; return x` → `()`
- `struct P { var x = 2 { didSet { «y += 1» } }; var y = 0 }; var p = P(); p.x = 3; return p.y` → `()` **Default**

## Collections and sequences

- `return [2,3,4].filter { «$0 > 2» }` → `!($0 > 2)` **Default**
- `return «[2,3,4].filter { $0 > 2 }»` → `[2,3,4]` **Default**
- `return [2,3,4].«allSatisfy» { $0 > 2 }` → `contains` **Default**
- `return [2,3,4].«firstIndex»(where: { $0 > 2 }) as Any` → `lastIndex` **Default**
- `return [2,3,4].«prefix»(while: { $0 < 4 })` → `drop` **Default**
- `return [2,3,4].reduce(2, «+»)` → `*` **Default**
- `return [2,3,4].reduce(«2», +)` → `8`
- `return [2,3,4].sorted(by: «<»)` → `>` **Default**
- `return Array(«[2,3].reversed()»)` → `[2,3]`
- `return [2,3].map { «$0 * 2» }` → `$0` **Default**
- `return ["2","a"].«compactMap» { Int($0) }` → `map`
- `return [[2],[3]].«flatMap» { $0 }` → `map`
- `return Array(zip(«[2,3],[4,5]»)).map { $0.0 }` → `[4,5],[2,3]`
- `return [3,2].enumerated().map { $0.«offset» }` → `element`
- `return «[3,2].count»` → `[3,2].count - 1`
- `return «[3,2].isEmpty»` → `![3,2].isEmpty` **Default**
- `return [3,2,4][«0»]` → `2`
- `return [«3, »2,4]` → `∅`
- `return [«3,2»,4]` → `2,3`
- `return [3,2«,4»]` → `,4,4`
- `var x = [3,2]; return x.«removeFirst»()` → `removeLast` **Default**
- `var x = [3,2]; x.«append(4)»; return x` → `insert(4, at: 0)` **Default**
- `var x = [3,2]; «x.removeAll()»; return x` → `x.removeLast()`
- `return Set([2,3]).«union»([3,4]).sorted()` → `intersection` **Default**
- `return Set([2,3]).«intersection»([3,4]).sorted()` → `symmetricDifference` **Default**
- `return Set([2,3]).«subtracting»([3,4]).sorted()` → `union` **Default**
- `return Set([2]).«isSubset»(of: [2,3])` → `isSuperset` **Default**
- `return Set([2]).«isSubset»(of: [2])` → `isStrictSubset` **Default**
- `return [2:3].merging([2:4]) { old,new in «old» }[2] as Any` → `new` **Default**
- `return [«2:3, »4:5].count` → `∅`
- `return [2:3,4:5][«2»] as Any` → `4`
- `var x = [2:3]; «x[2] = 4»; return x[2] as Any` → `x[2] = nil`
- `var x = [2:3]; «x.removeValue(forKey: 2)»; return x.count` → `()`

## Text, Unicode and Foundation

- `return «"a"»` → `""`
- `return «""»` → `" "` **Default**
- `return "« hello »"` → `hello` **Default**
- `return «"ab" + "cd"»` → `"ab"` **Default**
- `return «"ab" + "cd"»` → `"cd" + "ab"` **Default**
- `let x = 3; return "v«\(x)»!"` → `∅`
- `let x = 3, y = 8; return "v\(«x»)"` → `y`
- `return ["a","b"].joined(«separator: ","»)` → `∅` **Default**
- `return "a,,b".split(separator: ","«, omittingEmptySubsequences: false»)` → `∅` **Default**
- `return "aaa".replacingOccurrences(of: «"a", with: "b"»)` → `"b", with: "a"`
- `return "ABC".compare("abc", options: «.caseInsensitive»).rawValue` → `[]` **Default**
- `return " a ".trimmingCharacters(in: «.whitespaces»)` → `.newlines` **Default**
- `return "👩‍🚀".«count»` → `utf8.count` **Default**
- `return "🙂".«count»` → `utf16.count` **Default**
- `return "e\u{301}".«count»` → `unicodeScalars.count` **Default**
- `return "a1".range(of: "«[0-9]»", options: .regularExpression) != nil` → `^[0-9]` **Default**
- `return "a1".range(of: "[0-9]«+»", options: .regularExpression) != nil` → `{2}` **Default**
- `return "a1".range(of: "«[0-9]»", options: .regularExpression) != nil` → `[A-Z]` **Default**
- `return "a1".range(of: "[0-9]", options: «.regularExpression») != nil` → `[]` **Default**
- `return Date(timeIntervalSince1970: 9).«timeIntervalSince1970»` → `timeIntervalSinceReferenceDate` **Default**
- `return Date(timeIntervalSince1970: 9).addingTimeInterval(«2»).timeIntervalSince1970` → `-2` **Default**
- `return URL(fileURLWithPath: "/a/b.txt").«lastPathComponent»` → `pathExtension` **Default**
- `return Data(repeating: 7, count: 60).base64EncodedString(options: «.lineLength64Characters»).count` → `[]` **Default**
- `return String(15, radix: «16»)` → `10` **Default**
- `return String(15, radix: 16, uppercase: «1 == 1»)` → `false` **Default**
- `return Duration.«seconds»(2)` → `milliseconds` **Default**

## Dispatch, lifetime and structured data

- `class A { func n() -> Int { 2 } }; class B: A { override func n() -> Int { «7» } }; return B().n()` → `super.n()`
- `class A {}; let a = A(), b = «A()»; return a === b` → `a`
- `class A {}; var a: A? = A(); «weak »var b = a; a = nil; return b == nil` → `∅`
- `struct A { var x = 2; lazy var y = «x» }; var a = A(); a.x = 3; return a.y` → `2`
- `struct A { init?(_ x: Int) { if x < 0 { «return nil» } } }; return A(-2) == nil` → `return`
- `struct A { var x = 2; mutating func g() { «x += 3» } }; var a = A(); a.g(); return a.x` → `x -= 7`
- `struct A { var x = 2; var y: Int { get { x } set { x = «newValue» } } }; var a = A(); a.y = 4; return a.x` → `0`
- `struct A { subscript(_ i: Int) -> Int { «i» } }; return A()[3]` → `0`
- `struct A: Decodable { let x: Int; enum CodingKeys: String, CodingKey { case x = "«a»" } }; return try! JSONDecoder().decode(A.self, from: Data(#"{"a":2,"b":3}"#.utf8)).x` → `b`

## Concurrency

- `async let x = 2; async let y = 3; return await «x»` → `y`
- `let t = Task { 2 }; return «await t.value»` → `0`
- `let t = Task { 2 }; «t.cancel()»; return t.isCancelled` → `()`
- `let t = Task { 2 }; return «t.isCancelled»` → `!t.isCancelled` **Default**
- `return await withTaskGroup(of: Int.self) { group in «group.addTask { 2 }»; var sum = 0; for await v in group { sum += v }; return sum }` → `()`
- `return await withTaskGroup(of: Int.self) { group in «group.cancelAll()»; return group.isCancelled }` → `()`
- `return await withCheckedContinuation { c in c.resume(returning: «2») } as Int` → `8`
- `let stream = AsyncStream<Int> { c in «c.yield(2)»; c.finish() }; var sum = 0; for await x in stream { sum += x }; return sum` → `()`
- `let stream = AsyncStream<Int>(bufferingPolicy: .«bufferingNewest»(1)) { c in c.yield(2); c.yield(3); c.finish() }; var sum = 0; for await x in stream { sum += x }; return sum` → `bufferingOldest` **Default**
- `let stream = AsyncStream<Int> { c in c.yield(2); c.yield(3); c.finish() }; var sum = 0; for await x in stream { sum += x; «break» }; return sum` → `()`
- `actor A { var x = 2; func add() { x += 1 } }; let a = A(); «await a.add()»; return await a.x` → `()`
- `actor A { var x = 2; func add() { x += 1 } }; let a = A(); «await a.add()»; return await a.x` → `await a.add(); await a.add()`

## Further candidates

The [discovery checks](areas.md) show which of these ideas mutaswift can generate. Some require a separate build, a controlled scheduler or framework fixtures.

| Area | Additional mutations to try |
| --- | --- |
| Numbers | Switch checked and wrapping math at overflow, negate a sign bit, shift by the bit width, clear a mask bit, replace finite values with signed zero or a subnormal, change decimal precision or tie breaking. |
| Operators | Change grouping and associativity, swap custom operators with compatible overloads, replace a pattern match with its complement, force evaluation of a short-circuited right operand. |
| Branches | Drop or reorder conditions, invert availability tests, remove an early return, swap switch expression results, widen enum payload patterns, remove a case guard or replace a binding with a wildcard. |
| Iteration | Skip the first or last iteration, change a labeled break target, delete a loop update, move the exit test, reorder nested loops, change a stride endpoint or step. Bound execution time. |
| Flow and effects | Swap adjacent writes, move a read before a write, change the destination of an inout update, reorder deferred actions, skip one callback, invoke a callback twice, return stale cached state. |
| Error propagation | Throw a different typed error, reorder overlapping catches, rethrow instead of recovering, change a failure mapping, introduce or remove forced tries, turn a failable initializer into a trap. |
| Types | Change a conditional cast to a forced cast, alter a nested optional layer, swap a protocol implementation with its default, substitute a compatible generic specialization, change an associated type or a type-erased adapter. |
| Value and reference semantics | Replace copies with aliases, use a fresh instance instead of a shared instance, switch capture strength, change a capture from a snapshot to a live read, omit copy-on-write separation or a deinitializer effect. |
| Properties | Bypass a wrapper, change a projected value, swap old and new observer values, drop a setter write, change lazy initialization time or redirect a writable key path. |
| Sequences | Change eager to lazy evaluation, consume an iterator twice, reverse a tie breaker, change a grouping key, alter a dictionary default, misalign a zip, change a slice index origin or swap stable and unstable order. |
| Strings and patterns | Replace a grapheme boundary with a scalar boundary, change normalization or locale, drop a regex anchor, invert a character class, swap greedy and reluctant matching, select another capture or change replacement count. |
| Serialization | Omit an encoded field, swap keys of the same type, replace a missing value with null, change date or data coding strategy, change byte order or truncate a payload in a fixture. |
| Foundation | Change calendar, time zone, date component, URL path escaping, query item order, path normalization, unit conversion, format precision, cache expiry or notification name. |
| Concurrency | Swap structured and detached tasks, serialize parallel work, move an actor read across a suspension point, change task priority, omit cancellation checks, swap deadline units, delay stream completion, drop or duplicate a continuation resume. Isolate hangs and traps. |
| UI and reactive code | Reorder SwiftUI modifiers, swap binding targets, remove a state update, invert animation completion, change Combine demand, swap debounce and throttle, drop a subscription or replace a scheduler. |
| Build and declarations | Change conditional compilation flags, availability annotations, enum raw representations, result builder branches, macro arguments or generated members. Compile separately per target. |

## Verify the examples

From the root of a [mutaswift checkout](../README.md#try-it-on-a-sample-package) on macOS with Xcode and Python 3.9 or later, run

```sh
swift build -c release
python3 Benchmarks/gaps.py
```

The script checks which catalog flags produce each exact edit. It compiles the original and changed functions in Swift 6 mode and compares their results across repeated runs. Add `--execute` to replay the edits against generated XCTest cases through SwiftPM. See the [verification report](../Evidence/verification.md) for recorded results.

## How the list was assembled

The starting point was the SwiftSyntax visitor. I compared it with [SwiftMutator’s operator catalog](https://github.com/Joseph-Cursio/SwiftMutator/blob/09216c1641ba8ccdda0c41f50f79768d03a0899f/Docs/mutation_operators.md), [swift-mutants’ rule tables](https://github.com/P4suta/swift-mutants/blob/434ecb71cf392a3f0f1c480f09a2418e944bfd37/Sources/SwiftMutantsDiscover/RuleTables.swift) and [swift-mutation-testing](https://github.com/ericodx/swift-mutation-testing/blob/v1.7.1/README.md). Those references suggest alternatives to test.

The language review covered [advanced operators](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/advancedoperators/), [control flow](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/controlflow/), [optional chaining](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/optionalchaining/), [error handling](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/errorhandling/) and [concurrency](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/concurrency/).
