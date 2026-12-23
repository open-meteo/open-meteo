## Performance

- Avoid intermediate arrays and unnecessary allocations in hot paths. Prefer single-pass loops and reserve known capacities.
- Prefer `~Copyable` for uniquely owned resources. Use `borrowing` for reads, `consuming` for ownership transfers, and `inout` for in-place updates.
- Prefer `Span`, `RawSpan`, or slices for temporary views. Reuse uniquely owned buffers to avoid copy-on-write allocations.
- Prefer concrete types and generics over `any` existentials in hot paths.
- Avoid strings and interpolation where feasible. Prefer `rangeFast(of:)` over `range(of:)` for exact UTF-8 matches.
- Use `StringEnumHashable` for String-backed enums with 1–2 byte tags and `SingleCaseStringEnumHashable` for single-case enums. Otherwise, implement `hash(into:)` if the default hashes a string `rawValue`.
- Use `@inline(__always)` sparingly. Benchmark performance changes in release builds.

## Safety

- Validate inputs explicitly. Release builds use `-Ounchecked`, which removes `assert` and `precondition` checks.
- Never use hash values to determine equality.
- Propagate errors unless recovery is intentional. Avoid `try?` when failures matter.
- Prefer task-owned state > atomics > actors > mutexes. Never hold a lock across `await`.
- Consider task groups with local aggregation, `AsyncStream` for message passing, or SwiftNIO event-loop confinement.
- Document why any use of `@unchecked Sendable` or `nonisolated(unsafe)` is safe.

## Open-Meteo conventions

- Preserve `Float.nan` for missing meteorological data.
- Prefer `Float` for weather data. Use `Double` when precision requires it.
- Use `Timestamp` and `TimerangeDt` for time calculations.
- Avoid Foundation date parsing and formatting. Use `Timestamp` and helpers in package `OmTime`.
- Maintain Linux x86-64 and macOS ARM64 compatibility.

## Maintainability

- Revisit function and variable names when editing code. Choose names that make intent clear.
- Prefer `let`, value types, and the narrowest practical access level.
- Prefer protocols over class inheritance. Keep classes `final`.
- Avoid nested functions. Prefer `@inlinable static func` for helpers.
- Explain the rationale for numerical constants and optimizations in comments.
- When removing code, trace removed calls and delete any functions or dependencies left unused.
- Avoid unrelated formatting changes.

## Testing

- Use Swift Testing with `@Test` and `#expect`. Prefer existing test files.
- Prefer hardcoded expected values verified independently of the implementation.
- Keep tests fast and focused. Skip trivial or redundant checks.
- Test the final production code directly. Remove exploratory tests used only to resolve assumptions.
- Add regression tests for bug fixes.
