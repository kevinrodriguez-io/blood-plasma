#include <atomic>
#include <cassert>
#include <cmath>
#include <condition_variable>
#include <iostream>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>
#include "pulse.hpp"

int main() {
    pulse::verify_abi();
    auto board = pulse::PulseBoard::create("Cpp16ThreadStress");

    constexpr int kWaves = 4;
    constexpr int kThreads = 16;
    constexpr int kIters = 25;
    std::atomic<int> completed{0};
    std::atomic<int> errors{0};

    for (int wave = 0; wave < kWaves; ++wave) {
        std::mutex gate_mu;
        std::condition_variable gate_cv;
        int ready = 0;
        bool go = false;

        std::vector<std::thread> workers;
        workers.reserve(kThreads);
        for (int tid = 0; tid < kThreads; ++tid) {
            workers.emplace_back([&, wave, tid]() {
                {
                    std::unique_lock<std::mutex> lk(gate_mu);
                    ready++;
                    gate_cv.notify_all();
                    gate_cv.wait(lk, [&]() { return go; });
                }
                std::vector<pulse::MetricSample> samples = {
                    { tid, 40.0, 1.0 },
                    { tid + 1, 80.0, 3.0 },
                };
                try {
                    for (int i = 0; i < kIters; ++i) {
                        auto item = board.add_task(
                            "cpp-w" + std::to_string(wave) + "-t" + std::to_string(tid) + "-i" + std::to_string(i),
                            static_cast<uint32_t>((i % 10) + 1),
                            static_cast<uint32_t>(((tid + i) % 10) + 1)
                        );
                        if (item.id == 0) { errors.fetch_add(1); return; }

                        if (i % 5 == 0) {
                            auto snap = board.snapshot();
                            if (snap.revision < 2) { errors.fetch_add(1); return; }
                        }
                        if (board.task_count() == 0) { errors.fetch_add(1); return; }

                        double avg = pulse::summarize_samples(samples);
                        if (std::abs(avg - 70.0) > 1e-9) { errors.fetch_add(1); return; }

                        if (i % 4 == 0) {
                            auto claimed = board.claim_next("cpp-worker-" + std::to_string(tid));
                            if (claimed.has_value()) {
                                (void)board.complete_task(claimed->id, 19.5);
                                completed.fetch_add(1);
                            }
                        }
                    }
                } catch (const std::exception &e) {
                    std::cerr << "Worker error: " << e.what() << "\n";
                    errors.fetch_add(1);
                }
                // Thread exits -> thread_local ~AutoThreadState() invokes blood_thread_leave()
            });
        }

        {
            std::unique_lock<std::mutex> lk(gate_mu);
            gate_cv.wait(lk, [&]() { return ready == kThreads; });
            go = true;
        }
        gate_cv.notify_all();
        for (auto &th : workers) th.join();
    }

    assert(errors.load() == 0);
    const uint64_t expected = static_cast<uint64_t>(kWaves * kThreads * kIters);
    assert(board.task_count() == expected);
    auto snap = board.snapshot();
    assert(snap.tasks.size() == expected);
    std::set<uint64_t> ids;
    for (const auto &t : snap.tasks) ids.insert(t.id);
    assert(ids.size() == expected);
    assert(completed.load() > 0);
    assert(!pulse::last_trap().has_value());

    std::cout << "PASS: C++23 16-thread PulseBoard stress (" << kWaves << " waves x " << kThreads
              << " OS threads = " << expected << " tasks, " << completed.load()
              << " completed, clean thread teardown)!\n";
    return 0;
}
