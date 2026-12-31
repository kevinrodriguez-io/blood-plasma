# Kotlin, Android, Compose & KMP Target

- **Generators:** [`pkg/plasma/gen_kotlin.blood`](../../pkg/plasma/gen_kotlin.blood), [`pkg/plasma/gen_panama.blood`](../../pkg/plasma/gen_panama.blood)
- **Tier:** First-class (Tier 1)
- **Output layout:** `build.gradle.kts`, `src/main/kotlin/blood/<pfx>/<Module>.kt`, `jni/{<pfx>.h,<pfx>_jni.c}`, `kmp/commonMain/kotlin/blood/<pfx>/kmp/<Module>Platform.kt`

## Key Features

- Zero-JNA generated JNI C bridge (`*_jni.c`), verified with `-Xcheck:jni` in CI.
- Optional **JDK 22+ Panama FFM** zero-C-glue desktop JVM backend (`--panama`, enabled by default in `plasma pack`).
- Immutable `data class` records and `sealed class <Error>(message: String) : Exception(message)` typed errors.
- `AutoCloseable` object handles with `AtomicBoolean` double-close protection.
- Jetpack Compose reactive stores (`<Object>Store`) for observable objects.
- Kotlin Multiplatform (`kmp`) scaffolding for `commonMain`, `androidMain`, `jvmMain`, and `iosMain` (`cinterop`).
- KDoc `/** ... */` comments preserved from Blood source.

## Idiomatic Usage

```kotlin
val total = sumCandles(listOf(Candle(ts = 1, open = 10.0, close = 12.5)))
Ledger.create("Alice", 1000).use { ledger ->
    val afterDep = ledger.deposit(amount = 500, memo = "payroll")
}
```

See [`apps/pulse/kotlin/PulseComposeScreen.kt`](../../apps/pulse/kotlin/PulseComposeScreen.kt) for a Compose view model example.

## Packaging (Android & KMP)

```sh
plasma pack android examples/ledger --out dist/android
plasma pack kmp examples/ledger --out dist/kmp
```

Configure `abis`, `min_sdk` (default `24`), `compile_sdk` (default `35`), `maven_group`, `maven_artifact`, `android_namespace`, `ndk_path`, `java_home`, `coroutines_jar`, `include_panama`, and `include_jvm_host` in [`plasma.toml`](../reference/plasma-toml.md). On non-macOS hosts, set `ios_slices = []` under `[pack.kmp]`.
