import Foundation

func expect(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

@main
struct TestRichSwift {
static func main() {
do {
    try RichPlasma.verifyABI()

    // 1. Refinement validation
    var portFailed = false
    do { _ = try Port(0) } catch { portFailed = true }
    expect(portFailed, "Port(0) must throw")

    var ratioFailed = false
    do { _ = try Ratio(1.5) } catch { ratioFailed = true }
    expect(ratioFailed, "Ratio(1.5) must throw")

    expect(echoPort(port: try Port(8443)) == 8443, "echoPort")

    // 2. EventRecord with default fields omitted + default param `deltaMs = 50` omitted
    let uid = UUID(uuidString: "01020304-0506-0708-090a-0b0c0d0e0f10")!
    let url = URL(string: "https://blood-lang.org/swift6")!
    let ts = Date(timeIntervalSince1970: 1_700_000_000.5)
    let ev = EventRecord(
        id: uid,
        endpoint: url,
        latency: .milliseconds(120),
        recordedAt: ts,
        monotonic: 777_000,
        coord: (-9, "cupertino"),
        nested: ["nums": [1, nil, 9]]
        // tags, port, ratio, severity, note, enabled ALL defaulted!
    )
    expect(ev.tags.isEmpty, "default tags empty")
    expect(ev.port.value == 8080, "default port 8080")
    expect(abs(ev.ratio.value - 0.5) < 1e-9, "default ratio 0.5")
    expect(ev.severity == .info, "default severity info")
    expect(ev.note == nil, "default note nil")
    expect(ev.enabled == true, "default enabled true")

    let rt = roundtripEvent(ev: ev) // default deltaMs = 50
    expect(rt.id == uid, "UUID round-trip")
    expect(rt.endpoint == url, "URL round-trip")
    expect(rt.latency == .milliseconds(170), "Duration round-trip +50ms")
    expect(abs(rt.recordedAt.timeIntervalSince1970 - ts.timeIntervalSince1970) < 1e-6, "Date round-trip")
    expect(rt.monotonic == 777_001, "Instant monotonic +1")
    expect(rt.coord.0 == -9 && rt.coord.1 == "cupertino", "Tuple round-trip")
    expect(rt.nested["nums"] == [1, nil, 9], "Nested map/vec/opt round-trip")
    expect(rt.port.value == 8080, "Refined Port round-trip")

    // 3. Recursive indirect enum Expr + default scale
    let tree: Expr = .add(left: .lit(v0: 15), right: .neg(inner: .lit(v0: 4)))
    expect(evalExpr(expr: tree) == 11, "evalExpr default scale=1")
    expect(evalExpr(expr: tree, scale: 3) == 33, "evalExpr scale=3")
    let negTree = negateExpr(expr: tree)
    expect(evalExpr(expr: negTree) == -11, "negateExpr round-trip")

    // 4. Typed multi-error throws(IoErrOrParseErr) + default refined port = Port(443)
    expect(try parseAndConnect(input: "apple") == "connected:apple:443", "default port 443")
    expect(try parseAndConnect(input: "apple", port: try Port(9090)) == "connected:apple:9090", "explicit port")

    do {
        _ = try parseAndConnect(input: "bad_syntax")
        expect(false, "expected bad_syntax error")
    } catch {
        expect(error == .parseErr(error: .invalid(line: 7)), "ParseErr.invalid(7)")
    }
    do {
        _ = try parseAndConnect(input: "bad_io")
        expect(false, "expected bad_io error")
    } catch {
        expect(error == .ioErr(error: .invalid(detail: "peer reset")), "IoErr.invalid")
    }
    do {
        _ = try parseAndConnect(input: "closed")
        expect(false, "expected closed error")
    } catch {
        expect(error == .ioErr(error: .closed), "IoErr.closed")
    }

    // 5. Zero-copy PlasmaOwnedSlice<Double> & PlasmaOwnedSlice<UInt8>
    let ramp = makeF64Ramp() // default n = 4
    expect(ramp.count == 4, "ramp count")
    expect(abs(ramp.buffer[3] - 4.5) < 1e-9, "ramp[3] == 4.5")
    ramp.close()

    let pat = makeU8Pattern() // default n = 8
    expect(pat.count == 8 && pat.buffer[5] == 15, "u8 pattern")
    pat.close()

    // 6. Zero-copy ParticleSoA + ParticleSoAView round-trip
    let batch = makeParticles() // default count = 4
    expect(batch.count == 4, "particles count")
    expect(abs(batch.x[3] - 7.0) < 1e-9, "particles.x[3]")
    expect(abs(batch.y[1] - (-2.5)) < 1e-9, "particles.y[1]")
    expect(abs(Double(batch.mass[2]) - 3.0) < 1e-6, "particles.mass[2]")
    let wsum = weightedXSum(particles: batch.copyView())
    expect(abs(wsum - 50.0) < 1e-9, "weightedXSum == 50.0")
    batch.close()

    print("PASS: Swift 6 Issue #6 live test (DocC, all rich types, indirect Expr, typed multi-fails, refinements, defaults, OwnedSlice & std.SoA)!")
} catch {
    fputs("FAIL: unexpected error: \(error)\n", stderr)
    exit(1)
}
}
}
