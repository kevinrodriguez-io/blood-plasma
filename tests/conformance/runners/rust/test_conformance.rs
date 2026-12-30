extern crate conformance_plasma;

use std::collections::BTreeMap;
use std::thread;

extern "C" {
    fn conformance_abi_hash() -> u64;
    fn conformance_stress_counter_new(
        in_ptr: *const u8,
        in_len: usize,
        out_ptr: *mut u8,
        out_cap: usize,
        out_written: *mut u64,
        out_handle: *mut u64,
    ) -> u32;
    fn conformance_stress_counter_add(handle: u64, delta: i64) -> i64;
    fn conformance_stress_counter_value(handle: u64) -> i64;
    fn conformance_stress_counter_label(
        handle: u64,
        in_ptr: *const u8,
        in_len: usize,
        out_ptr: *mut u8,
        out_cap: usize,
        out_written: *mut u64,
        out_handle: *mut u64,
    ) -> u32;
    fn conformance_stress_counter_drop(handle: u64) -> u32;
}

fn main() {
    // 1. ABI verification + mismatch rejection
    conformance_plasma::verify_abi().expect("ABI mismatch");
    let raw_hash = unsafe { conformance_abi_hash() };
    assert_eq!(raw_hash, conformance_plasma::PLASMA_ABI_HASH);
    assert_ne!(raw_hash, conformance_plasma::PLASMA_ABI_HASH ^ 1);

    // 2. Numeric extremes & IEEE-754 specials
    assert_eq!(conformance_plasma::echo_bool(true), true);
    assert_eq!(conformance_plasma::echo_bool(false), false);
    assert_eq!(conformance_plasma::echo_i8(i8::MIN), i8::MIN);
    assert_eq!(conformance_plasma::echo_i8(i8::MAX), i8::MAX);
    assert_eq!(conformance_plasma::echo_u8(u8::MAX), u8::MAX);
    assert_eq!(conformance_plasma::echo_i16(i16::MIN), i16::MIN);
    assert_eq!(conformance_plasma::echo_u16(u16::MAX), u16::MAX);
    assert_eq!(conformance_plasma::echo_i32(i32::MIN), i32::MIN);
    assert_eq!(conformance_plasma::echo_u32(u32::MAX), u32::MAX);
    assert_eq!(conformance_plasma::echo_i64(i64::MIN), i64::MIN);
    assert_eq!(conformance_plasma::echo_i64(i64::MAX), i64::MAX);
    assert_eq!(conformance_plasma::echo_u64(u64::MAX), u64::MAX);
    assert_eq!(
        conformance_plasma::echo_priority(conformance_plasma::Priority::Critical),
        conformance_plasma::Priority::Critical
    );

    assert!(conformance_plasma::echo_f32(f32::NAN).is_nan());
    assert_eq!(conformance_plasma::echo_f32(f32::INFINITY), f32::INFINITY);
    assert_eq!(conformance_plasma::echo_f32(f32::NEG_INFINITY), f32::NEG_INFINITY);
    assert_eq!(conformance_plasma::f32_bits(-0.0_f32), 0x8000_0000_u32);
    assert_eq!(conformance_plasma::f32_bits(f32::from_bits(1)), 1_u32);
    assert_eq!(conformance_plasma::echo_f32(-0.0_f32).to_bits(), 0x8000_0000_u32);

    assert!(conformance_plasma::echo_f64(f64::NAN).is_nan());
    assert_eq!(conformance_plasma::echo_f64(f64::INFINITY), f64::INFINITY);
    assert_eq!(conformance_plasma::echo_f64(f64::NEG_INFINITY), f64::NEG_INFINITY);
    assert_eq!(conformance_plasma::f64_bits(-0.0_f64), 0x8000_0000_0000_0000_u64);
    assert_eq!(conformance_plasma::f64_bits(f64::from_bits(1)), 1_u64);
    assert_eq!(conformance_plasma::echo_f64(-0.0_f64).to_bits(), 0x8000_0000_0000_0000_u64);

    // Tier 1 Blittable POD + nested @align(16) slice + multi-slice
    let ex = conformance_plasma::NumericExtremes {
        v_i8: i8::MIN,
        v_u8: u8::MAX,
        v_i16: i16::MIN,
        v_u16: u16::MAX,
        v_i32: i32::MIN,
        v_u32: u32::MAX,
        v_i64: i64::MIN,
        v_u64: u64::MAX,
        v_f32: -0.0_f32,
        v_f64: f64::from_bits(1),
        priority: conformance_plasma::Priority::High,
    };
    let ex2 = conformance_plasma::echo_extremes(ex);
    assert_eq!(ex2.v_i64, i64::MIN);
    assert_eq!(ex2.v_u64, u64::MAX);
    assert_eq!(ex2.v_f32.to_bits(), 0x8000_0000_u32);
    assert_eq!(ex2.v_f64.to_bits(), 1_u64);
    assert_eq!(ex2.priority, conformance_plasma::Priority::High);

    let padded = [
        conformance_plasma::OuterPadded {
            tag: 3,
            inner: conformance_plasma::Aligned16 { id: 1, weight: 10.5 },
        },
        conformance_plasma::OuterPadded {
            tag: 7,
            inner: conformance_plasma::Aligned16 { id: 2, weight: 20.25 },
        },
    ];
    assert!((conformance_plasma::sum_outer_padded(&padded) - 40.75).abs() < 1e-12);
    assert!((conformance_plasma::dot_f64_slices(&[1.0, 2.0, 3.0], &[4.0, 5.0, 6.0]) - 32.0).abs() < 1e-12);

    // 3. Unicode + NUL-adjacent bytes + 64 KiB+ spill strings
    assert_eq!(conformance_plasma::echo_str(""), "");
    let uni = "مرحبا שלום 👨‍👩‍👧‍👦 👩🏽‍🔬 🏳️‍🌈 e\u{0301} 血液プラズマ";
    assert_eq!(conformance_plasma::echo_str(uni), uni);
    assert_eq!(conformance_plasma::str_byte_len(uni), uni.len() as u64);

    let nul_bytes = vec![0u8, 65, 0, 255, 0, 127, 0];
    assert_eq!(conformance_plasma::echo_bytes(&nul_bytes), nul_bytes);

    let spill = conformance_plasma::make_spill_str(70_000, b'R');
    assert_eq!(spill.len(), 70_000);
    assert!(spill.bytes().all(|b| b == b'R'));
    assert_eq!(conformance_plasma::echo_str(&spill), spill);

    // 4. Deeply nested Option<Vec<Map<str, PayloadEnum>>> & typed errors
    let empty_env = conformance_plasma::NestedEnvelope {
        data: None,
        memo: None,
        flag: false,
    };
    assert_eq!(conformance_plasma::echo_envelope(empty_env.clone()), empty_env);

    let mut map = BTreeMap::new();
    map.insert("empty".to_string(), conformance_plasma::PayloadEnum::Empty);
    map.insert(
        "pair".to_string(),
        conformance_plasma::PayloadEnum::IntPair { lo: i64::MIN, hi: u64::MAX },
    );
    map.insert(
        "flt".to_string(),
        conformance_plasma::PayloadEnum::FloatSpecial {
            f32v: f32::NAN,
            f64v: -0.0_f64,
        },
    );
    map.insert(
        "blob".to_string(),
        conformance_plasma::PayloadEnum::TextBlob {
            text: uni.to_string(),
            bytes: nul_bytes.clone(),
        },
    );
    map.insert(
        "nested".to_string(),
        conformance_plasma::PayloadEnum::Nested {
            leaf: conformance_plasma::InnerLeaf {
                label: format!("rs:{}", uni),
                weight: -3.5,
                raw: nul_bytes.clone(),
            },
            priority: conformance_plasma::Priority::Critical,
        },
    );
    let env = conformance_plasma::NestedEnvelope {
        data: Some(vec![map]),
        memo: Some(uni.to_string()),
        flag: true,
    };
    let out = conformance_plasma::echo_envelope(env);
    assert!(out.flag);
    assert_eq!(out.memo.as_deref(), Some(uni));
    let rm = &out.data.as_ref().unwrap()[0];
    assert_eq!(rm.get("empty"), Some(&conformance_plasma::PayloadEnum::Empty));
    assert_eq!(
        rm.get("pair"),
        Some(&conformance_plasma::PayloadEnum::IntPair { lo: i64::MIN, hi: u64::MAX })
    );
    match rm.get("flt").unwrap() {
        conformance_plasma::PayloadEnum::FloatSpecial { f32v, f64v } => {
            assert!(f32v.is_nan());
            assert_eq!(f64v.to_bits(), 0x8000_0000_0000_0000_u64);
        }
        other => panic!("unexpected variant: {:?}", other),
    }
    assert_eq!(
        rm.get("blob"),
        Some(&conformance_plasma::PayloadEnum::TextBlob {
            text: uni.to_string(),
            bytes: nul_bytes.clone(),
        })
    );
    match rm.get("nested").unwrap() {
        conformance_plasma::PayloadEnum::Nested { leaf, priority } => {
            assert_eq!(*priority, conformance_plasma::Priority::Critical);
            assert_eq!(leaf.label, format!("rs:{}", uni));
            assert!((leaf.weight - (-3.5)).abs() < 1e-12);
            assert_eq!(leaf.raw, nul_bytes);
        }
        other => panic!("unexpected nested variant: {:?}", other),
    }

    assert_eq!(conformance_plasma::validate_key("rs", 42).unwrap(), "rs=42");
    assert_eq!(
        conformance_plasma::validate_key("", 1).unwrap_err(),
        conformance_plasma::ConformanceError::EmptyKey
    );
    assert_eq!(
        conformance_plasma::validate_key("k", -7).unwrap_err(),
        conformance_plasma::ConformanceError::NegativeInput { value: -7 }
    );
    assert!(matches!(
        conformance_plasma::validate_key("k", 2_000_000).unwrap_err(),
        conformance_plasma::ConformanceError::Overflow { .. }
    ));

    // 5. Object lifecycle: cross-thread handoff, 4-thread parallel handle stress (no host Mutex!),
    //    double-close, use-after-close (STATUS_BAD_HANDLE == 2), and 1,000-cycle leak loop.
    let mut ctor_in = Vec::new();
    ctor_in.extend_from_slice(&(2u32.to_le_bytes()));
    ctor_in.extend_from_slice(b"rs");
    ctor_in.extend_from_slice(&(10i64.to_le_bytes()));
    let mut scratch = [0u8; 64];
    let mut written = 0u64;
    let mut spill = 0u64;
    let st_new = unsafe {
        conformance_stress_counter_new(
            ctor_in.as_ptr(),
            ctor_in.len(),
            scratch.as_mut_ptr(),
            scratch.len(),
            &mut written,
            &mut spill,
        )
    };
    assert_eq!(st_new, 0);
    assert_eq!(spill, 0);
    assert_eq!(scratch[0], 0);
    let raw_h = u64::from_le_bytes(scratch[1..9].try_into().unwrap());
    assert_ne!(raw_h, 0);

    // Cross-thread handle handoff across two OS threads: main -> t1 (+500) -> t2 (+500) -> main
    thread::spawn(move || {
        for _ in 0..500 {
            let _ = unsafe { conformance_stress_counter_add(raw_h, 1) };
        }
    })
    .join()
    .unwrap();
    thread::spawn(move || {
        for _ in 0..500 {
            let _ = unsafe { conformance_stress_counter_add(raw_h, 1) };
        }
    })
    .join()
    .unwrap();
    assert_eq!(unsafe { conformance_stress_counter_value(raw_h) }, 1010);

    // Concurrent same-handle mutation + reads across 4 OS threads (4 x 250 add(1) = +1000)
    let mut shared_threads = Vec::new();
    for _ in 0..4 {
        shared_threads.push(thread::spawn(move || {
            for i in 0..250 {
                let _ = unsafe { conformance_stress_counter_add(raw_h, 1) };
                if (i & 31) == 0 {
                    let _ = unsafe { conformance_stress_counter_value(raw_h) };
                }
            }
        }));
    }
    for th in shared_threads {
        th.join().unwrap();
    }
    assert_eq!(unsafe { conformance_stress_counter_value(raw_h) }, 2010);

    // Double-close safe (first returns 1, second returns 0) + use-after-close returns STATUS_BAD_HANDLE (2)
    assert_eq!(unsafe { conformance_stress_counter_drop(raw_h) }, 1);
    assert_eq!(unsafe { conformance_stress_counter_drop(raw_h) }, 0);
    let st_uac = unsafe {
        conformance_stress_counter_label(
            raw_h,
            std::ptr::null(),
            0,
            scratch.as_mut_ptr(),
            scratch.len(),
            &mut written,
            &mut spill,
        )
    };
    assert_eq!(st_uac, 2);
    assert_eq!(spill, 0);

    // Safe high-level StressCounter moved across OS threads + 4-thread parallel independent handles
    let mut ctr = conformance_plasma::StressCounter::new("rs", 10).unwrap();
    ctr = thread::spawn(move || {
        assert_eq!(ctr.add(500), 510);
        ctr
    })
    .join()
    .unwrap();
    assert_eq!(ctr.add(500), 1010);
    assert_eq!(ctr.value(), 1010);
    assert_eq!(ctr.label(), "rs:1010");
    assert_eq!(ctr.append_note(uni), 1);
    assert_eq!(ctr.notes(), vec![uni.to_string()]);
    drop(ctr);

    let mut parallel_threads = Vec::new();
    for tid in 0..4_i64 {
        let uni_owned = uni.to_string();
        parallel_threads.push(thread::spawn(move || {
            let mut local =
                conformance_plasma::StressCounter::new(&format!("rs-{}", tid), tid * 100).unwrap();
            for _ in 0..250 {
                let _ = local.add(1);
            }
            assert_eq!(local.value(), tid * 100 + 250);
            assert_eq!(local.label(), format!("rs-{}:{}", tid, tid * 100 + 250));
            assert_eq!(conformance_plasma::echo_str(&uni_owned), uni_owned);
            let sp = conformance_plasma::make_spill_str(5_000, b'A' + (tid as u8));
            assert_eq!(sp.len(), 5_000);
        }));
    }
    for th in parallel_threads {
        th.join().unwrap();
    }

    // Leak check: 1,000 objects created, mutated, and dropped
    for i in 0..1000_i64 {
        let mut tmp = conformance_plasma::StressCounter::new("leak", i).unwrap();
        assert_eq!(tmp.add(1), i + 1);
    }

    // 6. Trap propagation & clean recovery
    assert_eq!(conformance_plasma::trigger_trap_wire(0, "ok"), "ok:ok");
    let trap_res = std::panic::catch_unwind(|| {
        let _ = conformance_plasma::trigger_trap_wire(1, "boom");
    });
    assert!(trap_res.is_err());
    assert_eq!(conformance_plasma::trigger_trap_wire(0, "recovered"), "ok:recovered");

    println!("PASS: Rust universal conformance suite!");
}
