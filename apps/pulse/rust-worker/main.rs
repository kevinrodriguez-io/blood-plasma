extern crate pulse_plasma;

use std::env;
use std::io::{Read, Write};
use std::net::TcpStream;
use std::thread;
use std::time::{Duration, Instant};

fn http_post_json(addr: &str, path: &str, body: &str) -> Result<String, String> {
    let mut stream = TcpStream::connect(addr).map_err(|e| e.to_string())?;
    let req = format!(
        "POST {path} HTTP/1.1\r\nHost: {addr}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    );
    stream.write_all(req.as_bytes()).map_err(|e| e.to_string())?;
    let mut raw = String::new();
    stream.read_to_string(&mut raw).map_err(|e| e.to_string())?;
    let parts: Vec<&str> = raw.splitn(2, "\r\n\r\n").collect();
    Ok(parts.get(1).copied().unwrap_or("").to_string())
}

fn extract_u64(json: &str, key: &str) -> Option<u64> {
    let pat = format!("\"{key}\":");
    let start = json.find(&pat)? + pat.len();
    let rest = json[start..].trim_start();
    let digits: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
    digits.parse().ok()
}

fn extract_str(json: &str, key: &str) -> Option<String> {
    let pat = format!("\"{key}\":\"");
    let start = json.find(&pat)? + pat.len();
    let end = json[start..].find('"')?;
    Some(json[start..start + end].to_string())
}

fn main() {
    pulse_plasma::verify_abi().expect("Blood Plasma ABI hash mismatch in Rust worker");

    let addr = env::var("PULSE_ADDR").unwrap_or_else(|_| "127.0.0.1:8787".to_string());
    let worker_name = env::var("PULSE_WORKER").unwrap_or_else(|_| "rust-worker-arm64".to_string());
    let drain_mode = env::args().any(|a| a == "--drain");

    println!(
        "[rust-worker] started ({worker_name}) | Blood native ABI 0x{:016x}",
        pulse_plasma::PLASMA_ABI_HASH
    );

    let mut processed = 0u64;
    loop {
        let claim_body = format!("{{\"worker\":\"{worker_name}\"}}");
        let resp = match http_post_json(&addr, "/api/claim", &claim_body) {
            Ok(r) => r,
            Err(e) => {
                if drain_mode {
                    eprintln!("[rust-worker] server unreachable: {e}");
                    std::process::exit(1);
                }
                thread::sleep(Duration::from_millis(250));
                continue;
            }
        };

        if resp.contains("\"task\":null") {
            if drain_mode {
                println!("[rust-worker] drained {processed} task(s) cleanly.");
                break;
            }
            thread::sleep(Duration::from_millis(200));
            continue;
        }

        let id = extract_u64(&resp, "id").expect("task id");
        let title = extract_str(&resp, "title").unwrap_or_else(|| "untitled".to_string());
        let priority = extract_u64(&resp, "priority").unwrap_or(50) as u32;

        // Execute shared Blood core logic locally inside the Rust worker!
        let t0 = Instant::now();
        let badge = pulse_plasma::format_badge(&title, 8, 8).unwrap_or_else(|_| title.clone());
        let elapsed_us = t0.elapsed().as_nanos() as f64 / 1000.0;

        // Tier 1 zero-copy `@repr(C)` &[MetricSample] slice passed directly into Blood!
        let samples = [
            pulse_plasma::MetricSample {
                ts_ms: 1,
                latency_us: elapsed_us.max(12.5),
                load: 1.0,
            },
            pulse_plasma::MetricSample {
                ts_ms: 2,
                latency_us: (elapsed_us + 24.0).max(36.5),
                load: 3.0,
            },
        ];
        let weighted_latency = pulse_plasma::summarize_samples(&samples);

        let done_body = format!("{{\"id\":{id},\"latency_us\":{weighted_latency:.3}}}");
        let done_resp = http_post_json(&addr, "/api/complete", &done_body).expect("complete task");
        processed += 1;
        println!(
            "[rust-worker] completed task #{id} (prio={priority}) via Blood FFI -> {badge} | Tier-1 summarize_samples={weighted_latency:.2}us | server={done_resp}"
        );
    }
}
