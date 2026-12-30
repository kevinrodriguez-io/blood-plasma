use rich_plasma::*;
use std::collections::{BTreeMap, BTreeSet};
use std::time::{Duration, UNIX_EPOCH};

fn main() {
    verify_abi().expect("ABI mismatch");

    // 1. Refinement types
    assert!(Port::new(0).is_err());
    assert!(Ratio::new(-0.1).is_err());
    assert!(Ratio::new(1.1).is_err());
    let p8443 = Port::new(8443).expect("valid port");
    assert_eq!(echo_port(p8443), 8443);

    // 2. EventRecord with ALL BoltFFI rich standard types
    let uuid = [1u8, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
    let mut tags = BTreeSet::new();
    tags.insert("rust".to_string());
    tags.insert("soa".to_string());
    let mut nested = BTreeMap::new();
    nested.insert("k".to_string(), vec![Some(10), None, Some(-5)]);
    let ts = UNIX_EPOCH + Duration::from_nanos(1_700_000_000_123_456_789);
    let ev = EventRecord {
        id: uuid,
        endpoint: "https://blood-lang.org/rust".to_string(),
        latency: Duration::from_millis(120),
        recorded_at: ts,
        monotonic: 42_000,
        coord: (-7, "zone-a".to_string()),
        nested,
        tags,
        port: Port::new(8080).unwrap(),
        ratio: Ratio::new(0.75).unwrap(),
        severity: Severity::Warn,
        note: Some("hello".to_string()),
        enabled: true,
    };
    let rt = roundtrip_event(ev, 50);
    assert_eq!(rt.id, uuid);
    assert_eq!(rt.endpoint, "https://blood-lang.org/rust");
    assert_eq!(rt.latency, Duration::from_millis(170));
    assert_eq!(rt.recorded_at, ts);
    assert_eq!(rt.monotonic, 42_001);
    assert_eq!(rt.coord, (-7, "zone-a".to_string()));
    assert_eq!(rt.nested["k"], vec![Some(10), None, Some(-5)]);
    assert!(rt.tags.contains("rust") && rt.tags.contains("soa"));
    assert_eq!(rt.port.value(), 8080);
    assert!((rt.ratio.value() - 0.75).abs() < 1e-9);
    assert_eq!(rt.severity, Severity::Warn);
    assert_eq!(rt.note.as_deref(), Some("hello"));

    // 3. Recursive Box<Expr>
    let tree = Expr::Add {
        left: Box::new(Expr::Lit { v0: 20 }),
        right: Box::new(Expr::Neg { inner: Box::new(Expr::Lit { v0: 6 }) }),
    };
    assert_eq!(eval_expr(tree.clone(), 2), 28);
    let negated = negate_expr(tree);
    assert_eq!(eval_expr(negated, 1), -14);

    // 4. Multi-error union `IoErrOrParseErr` + `From<Member>` conversions
    let _conv1: IoErrOrParseErr = IoErr::Closed.into();
    let _conv2: IoErrOrParseErr = ParseErr::Empty.into();
    assert_eq!(parse_and_connect("host", Port::new(443).unwrap()).unwrap(), "connected:host:443");
    assert_eq!(
        parse_and_connect("", Port::new(443).unwrap()).unwrap_err(),
        IoErrOrParseErr::ParseErr { error: ParseErr::Empty }
    );
    assert_eq!(
        parse_and_connect("bad_syntax", Port::new(443).unwrap()).unwrap_err(),
        IoErrOrParseErr::ParseErr { error: ParseErr::Invalid { line: 7 } }
    );
    assert_eq!(
        parse_and_connect("bad_io", Port::new(443).unwrap()).unwrap_err(),
        IoErrOrParseErr::IoErr { error: IoErr::Invalid { detail: "peer reset".to_string() } }
    );
    assert_eq!(
        parse_and_connect("closed", Port::new(443).unwrap()).unwrap_err(),
        IoErrOrParseErr::IoErr { error: IoErr::Closed }
    );

    // 5. Zero-copy OwnedSlice<f64> and OwnedSlice<u8>
    let ramp = make_f64_ramp(5);
    assert_eq!(ramp.len(), 5);
    assert!((ramp[4] - 6.0).abs() < 1e-9);
    let pat = make_u8_pattern(6);
    assert_eq!(&*pat, &[0, 3, 6, 9, 12, 15]);

    // 6. Zero-copy Particle.SoA return + Particle.SoA.View round-trip
    let batch = make_particles(4);
    assert_eq!(batch.len(), 4);
    assert!((batch.x()[3] - 7.0).abs() < 1e-9);
    assert!((batch.y()[1] - (-2.5)).abs() < 1e-9);
    assert!((batch.mass()[2] - 3.0f32).abs() < 1e-6);
    let wsum = weighted_x_sum(batch.view());
    assert!((wsum - 50.0).abs() < 1e-9);

    // 7. Empty OwnedSlice & SoA + mismatched SoAView length check
    assert!(make_f64_ramp(0).is_empty());
    assert!(make_particles(0).is_empty());
    let mismatch = std::panic::catch_unwind(|| {
        weighted_x_sum(ParticleSoAView { x: &[1.0, 2.0], y: &[1.0], mass: &[1.0, 1.0] })
    });
    assert!(mismatch.is_err());

    // 8. Non-scalar OwnedSlice<Vec2>, Entity.SoA (nested Vec2 + Severity), and multi-param blittable
    let vecs = make_vec2_slice(3);
    assert_eq!(vecs.len(), 3);
    assert!((vecs[2].x - 3.0).abs() < 1e-9 && (vecs[2].y - (-4.0)).abs() < 1e-9);
    let ents = make_entities(3);
    assert_eq!(ents.len(), 3);
    assert!((ents.pos()[1].x - 11.0).abs() < 1e-9);
    assert_eq!(ents.severity(), &[Severity::Info, Severity::Warn, Severity::Fatal]);
    assert_eq!(ents.id(), &[100, 101, 102]);
    assert!((sum_active_entity_x(ents.view()) - 12.0).abs() < 1e-9);
    assert!((scale_vec2_and_sum(Vec2 { x: 3.0, y: 4.0 }, &[10.0, 20.0]) - 37.0).abs() < 1e-9);

    println!("PASS: Rust Issue #6 live test (all rich types, Box<Expr>, multi-fails, refinements, non-scalar OwnedSlice & std.SoA)!");
}
