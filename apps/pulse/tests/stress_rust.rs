extern crate pulse_plasma;

use std::collections::HashSet;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Barrier};
use std::thread;

extern "C" {
    fn pulse_buf_drain(handle: u64, dst_ptr: *mut u8, dst_len: usize) -> u64;
    fn pulse_pulse_board_new(in_ptr: *const u8, in_len: usize, out_ptr: *mut u8, out_cap: usize, out_written: *mut u64, out_handle: *mut u64) -> u32;
    fn pulse_pulse_board_drop(handle: u64) -> u32;
    fn pulse_pulse_board_task_count(handle: u64) -> u64;
    fn pulse_pulse_board_revision(handle: u64) -> u64;
    fn pulse_pulse_board_add_task(handle: u64, in_ptr: *const u8, in_len: usize, out_ptr: *mut u8, out_cap: usize, out_written: *mut u64, out_handle: *mut u64) -> u32;
    fn pulse_pulse_board_claim_next(handle: u64, in_ptr: *const u8, in_len: usize, out_ptr: *mut u8, out_cap: usize, out_written: *mut u64, out_handle: *mut u64) -> u32;
    fn pulse_pulse_board_complete_task(handle: u64, in_ptr: *const u8, in_len: usize, out_ptr: *mut u8, out_cap: usize, out_written: *mut u64, out_handle: *mut u64) -> u32;
    fn pulse_pulse_board_snapshot_json(handle: u64, in_ptr: *const u8, in_len: usize, out_ptr: *mut u8, out_cap: usize, out_written: *mut u64, out_handle: *mut u64) -> u32;
}

fn encode_str(s: &str) -> Vec<u8> {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(4 + b.len());
    out.extend_from_slice(&(b.len() as u32).to_le_bytes());
    out.extend_from_slice(b);
    out
}

fn encode_task_args(title: &str, urgency: u32, impact: u32) -> Vec<u8> {
    let mut out = encode_str(title);
    out.extend_from_slice(&urgency.to_le_bytes());
    out.extend_from_slice(&impact.to_le_bytes());
    out
}

fn call_raw_wire(
    f: impl FnOnce(*mut u8, usize, &mut u64, &mut u64) -> u32,
) -> Vec<u8> {
    let mut scratch = [0u8; 4096];
    let mut written: u64 = 0;
    let mut spill: u64 = 0;
    let st = f(scratch.as_mut_ptr(), scratch.len(), &mut written, &mut spill);
    assert!(pulse_plasma::last_trap().is_none(), "unexpected Blood trap: {:?}", pulse_plasma::last_trap());
    assert_eq!(st, 0, "unexpected FFI status {}", st);
    if spill == 0 {
        scratch[..written as usize].to_vec()
    } else {
        let mut out = vec![0u8; written as usize];
        unsafe { pulse_buf_drain(spill, out.as_mut_ptr(), out.len()); }
        out
    }
}

fn main() {
    pulse_plasma::verify_abi().expect("ABI check");

    // 1. Raw shared PulseBoard handle hammered directly by 16 concurrent Rust writer threads (no Rust mutex!)
    let name_bytes = encode_str("Rust16ThreadStress");
    let new_out = call_raw_wire(|o, cap, wr, sp| unsafe {
        pulse_pulse_board_new(name_bytes.as_ptr(), name_bytes.len(), o, cap, wr, sp)
    });
    let raw_handle = u64::from_le_bytes(new_out[0..8].try_into().unwrap());
    assert_ne!(raw_handle, 0);

    // 2. Also share a safe Arc<PulseBoard> read-hammered concurrently by all 16 threads
    let mut safe_board = pulse_plasma::PulseBoard::new("RustArcReaders");
    let _ = safe_board.add_task("seed-task", 9, 9).unwrap();
    let shared_safe = Arc::new(safe_board);

    const WAVES: usize = 2;
    const NUM_THREADS: usize = 16;
    const ITERS_PER_THREAD: usize = 25;
    let completed = Arc::new(AtomicU64::new(0));

    for wave in 0..WAVES {
        let barrier = Arc::new(Barrier::new(NUM_THREADS));
        let mut handles = Vec::with_capacity(NUM_THREADS);
        for tid in 0..NUM_THREADS {
            let b = Arc::clone(&barrier);
            let safe_ref = Arc::clone(&shared_safe);
            let comp = Arc::clone(&completed);
            handles.push(thread::spawn(move || {
                // Automatic thread_local! entry + Drop teardown on thread exit via safe API
                let _ = pulse_plasma::try_priority_score(8, 9).unwrap();
                let samples = [
                    pulse_plasma::MetricSample { ts_ms: tid as i64, latency_us: 40.0, load: 1.0 },
                    pulse_plasma::MetricSample { ts_ms: (tid + 1) as i64, latency_us: 80.0, load: 3.0 },
                ];
                b.wait();
                for i in 0..ITERS_PER_THREAD {
                    let title = format!("rs-w{}-t{}-i{}", wave, tid, i);
                    let args = encode_task_args(&title, ((i % 10) + 1) as u32, (((tid + i) % 10) + 1) as u32);
                    let add_out = call_raw_wire(|o, cap, wr, sp| unsafe {
                        pulse_pulse_board_add_task(raw_handle, args.as_ptr(), args.len(), o, cap, wr, sp)
                    });
                    assert_eq!(add_out[0], 0, "add_task returned PulseError");
                    let task_id = u64::from_le_bytes(add_out[1..9].try_into().unwrap());
                    assert!(task_id > 0);

                    if i % 5 == 0 {
                        let snap = safe_ref.try_snapshot().expect("safe snapshot");
                        assert_eq!(snap.tasks.len(), 1);
                        let raw_cnt = unsafe { pulse_pulse_board_task_count(raw_handle) };
                        assert!(raw_cnt > 0);
                    }
                    let avg = pulse_plasma::try_summarize_samples(&samples).unwrap();
                    assert!((avg - 70.0).abs() < 1e-9);

                    if i % 4 == 0 {
                        let wbytes = encode_str(&format!("rs-worker-{}", tid));
                        let cl_out = call_raw_wire(|o, cap, wr, sp| unsafe {
                            pulse_pulse_board_claim_next(raw_handle, wbytes.as_ptr(), wbytes.len(), o, cap, wr, sp)
                        });
                        if cl_out[0] != 0 {
                            let cid = u64::from_le_bytes(cl_out[1..9].try_into().unwrap());
                            let mut cargs = Vec::with_capacity(16);
                            cargs.extend_from_slice(&cid.to_le_bytes());
                            cargs.extend_from_slice(&25.5_f64.to_le_bytes());
                            let comp_out = call_raw_wire(|o, cap, wr, sp| unsafe {
                                pulse_pulse_board_complete_task(raw_handle, cargs.as_ptr(), cargs.len(), o, cap, wr, sp)
                            });
                            assert_eq!(comp_out[0], 0);
                            comp.fetch_add(1, Ordering::Relaxed);
                        }
                    }
                }
            }));
        }
        for h in handles {
            h.join().expect("worker thread panicked");
        }
    }

    let expected = (WAVES * NUM_THREADS * ITERS_PER_THREAD) as u64;
    let final_count = unsafe { pulse_pulse_board_task_count(raw_handle) };
    let final_rev = unsafe { pulse_pulse_board_revision(raw_handle) };
    assert_eq!(final_count, expected, "expected {} tasks, got {}", expected, final_count);
    assert!(final_rev >= expected + 1);
    assert!(completed.load(Ordering::Relaxed) > 0);

    // Inspect JSON snapshot to ensure unique task IDs and well-formed output
    let snap_bytes = call_raw_wire(|o, cap, wr, sp| unsafe {
        pulse_pulse_board_snapshot_json(raw_handle, std::ptr::null(), 0, o, cap, wr, sp)
    });
    let slen = u32::from_le_bytes(snap_bytes[0..4].try_into().unwrap()) as usize;
    let json = std::str::from_utf8(&snap_bytes[4..4 + slen]).unwrap();
    assert!(json.contains("Rust16ThreadStress"));
    let mut ids = HashSet::new();
    for part in json.split("\"id\":").skip(1) {
        let num_str: String = part.chars().take_while(|c| c.is_ascii_digit()).collect();
        ids.insert(num_str.parse::<u64>().unwrap());
    }
    assert_eq!(ids.len() as u64, expected);

    assert_eq!(unsafe { pulse_pulse_board_drop(raw_handle) }, 1);
    assert!(pulse_plasma::last_trap().is_none());
    drop(shared_safe);

    println!(
        "PASS: Rust 16-thread PulseBoard stress ({} waves x {} OS threads = {} tasks, {} completed, clean thread teardown)!",
        WAVES,
        NUM_THREADS,
        expected,
        completed.load(Ordering::Relaxed)
    );
}
