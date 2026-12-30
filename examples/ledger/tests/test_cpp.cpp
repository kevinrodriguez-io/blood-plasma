#include <cassert>
#include <chrono>
#include <cmath>
#include <iostream>
#include <limits>
#include <string>
#include <thread>
#include <vector>
#include "ledger.hpp"

struct TestAuditSink : public ledger::AuditSink {
    int fee_calls = 0;
    int tx_calls = 0;
    bool fail_next = false;
    bool panic_next = false;
    bool big_reply = false;
    ledger::Ledger *reentrant_target = nullptr;
    bool saw_reentrant_error = false;

    int64_t fee_override(int64_t amount_cents) override {
        fee_calls++;
        return amount_cents / 10; // 10%
    }

    std::string on_tx(std::string_view owner, int64_t delta_cents) override {
        tx_calls++;
        if (reentrant_target != nullptr) {
            auto *t = reentrant_target;
            reentrant_target = nullptr;
            try {
                t->deposit_audited(1, "nested", *this);
            } catch (const std::runtime_error &e) {
                std::string msg = e.what();
                if (msg.find("4") != std::string::npos) saw_reentrant_error = true;
            }
        }
        if (panic_next) {
            throw std::logic_error("unexpected host failure");
        }
        if (fail_next) {
            ledger::LedgerError err(ledger::LedgerError::Tag::InsufficientFunds, "Audit rejected");
            err.insufficient_funds_available = 50;
            err.insufficient_funds_requested = delta_cents;
            throw err;
        }
        if (big_reply) {
            return std::string(5200, 'C');
        }
        return "cpp:" + std::string(owner) + ":" + std::to_string(delta_cents);
    }
};

int main() {
    ledger::verify_abi();
    assert(ledger::add_cents(150, 275) == 425);
    assert(ledger::fee_bps(10000, 25) == 25);

    std::vector<ledger::Candle> candles = {
        { 1, 10.0, 12.5 },
        { 2, 12.5, 15.0 },
    };
    assert(std::abs(ledger::candle_mid(candles[0]) - 11.25) < 1e-9);
    assert(std::abs(ledger::sum_candles(candles) - 5.0) < 1e-9);
    assert(ledger::greet_owner("C++23") == "Blood Plasma welcomes C++23!");

    auto acct = ledger::Ledger::create("Bob", 1000);
    assert(acct.balance() == 1000);
    assert(acct.deposit(500, "payroll") == 1500);
    assert(acct.withdraw(200, "coffee") == 1300);

    bool caught = false;
    try {
        acct.withdraw(5000, "yacht");
    } catch (const ledger::LedgerError &e) {
        assert(e.tag == ledger::LedgerError::Tag::InsufficientFunds);
        assert(e.insufficient_funds_available == 1300);
        assert(e.insufficient_funds_requested == 5000);
        caught = true;
    }
    assert(caught);

    auto snap = acct.snapshot();
    assert(snap.owner == "Bob");
    assert(snap.balance_cents == 1300);
    assert(snap.notes.size() == 2);
    assert(snap.last_memo.has_value() && *snap.last_memo == "coffee");

    auto big = acct.large_report(300);
    assert(big.size() > 6000);
    assert(big.find("[299] owner=Bob balance=1300") != std::string::npos);

    // Bidirectional foreign service tests
    TestAuditSink sink;
    auto xfer = ledger::audited_transfer("Bob", 1000, sink);
    assert(xfer == "cpp:Bob:900|net=900|fee=100");
    assert(sink.fee_calls == 1 && sink.tx_calls == 1);

    // Typed error propagation from C++ service -> Blood -> C++
    sink.fail_next = true;
    bool caught_cb_err = false;
    try {
        ledger::audited_transfer("Bob", 1000, sink);
    } catch (const ledger::LedgerError &e) {
        assert(e.tag == ledger::LedgerError::Tag::InsufficientFunds);
        assert(e.insufficient_funds_available == 50);
        assert(e.insufficient_funds_requested == 900);
        caught_cb_err = true;
    }
    assert(caught_cb_err);
    sink.fail_next = false;

    // Reverse spill > 4 KiB
    sink.big_reply = true;
    auto big_xfer = ledger::audited_transfer("Bob", 1000, sink);
    assert(big_xfer.size() > 5200 && big_xfer.ends_with("|net=900|fee=100"));
    sink.big_reply = false;

    // Audited object method + transactional rollback + re-entrancy protection
    sink.fail_next = true;
    bool caught_dep_err = false;
    try {
        acct.deposit_audited(700, "rejected", sink);
    } catch (const ledger::LedgerError &e) {
        assert(e.tag == ledger::LedgerError::Tag::InsufficientFunds);
        caught_dep_err = true;
    }
    assert(caught_dep_err);
    assert(acct.balance() == 1300); // unchanged!
    sink.fail_next = false;

    sink.reentrant_target = &acct;
    auto dep_res = acct.deposit_audited(200, "verified", sink);
    assert(sink.saw_reentrant_error);
    assert(dep_res == "cpp:Bob:200|bal=1500");
    assert(acct.balance() == 1500);

    // Unexpected non-contract host exception -> clean STATUS_CALLBACK_FAILED (5) with handle restoration!
    sink.panic_next = true;
    bool caught_cb_fail = false;
    try {
        ledger::audited_transfer("Bob", 1000, sink);
    } catch (const std::runtime_error &e) {
        std::string msg = e.what();
        if (msg.find("status 5") != std::string::npos) caught_cb_fail = true;
    }
    assert(caught_cb_fail);

    // Trigger host exception inside stateful Ledger.deposit_audited and verify NO handle leak / .Busy poisoning!
    bool caught_method_fail = false;
    try {
        acct.deposit_audited(999, "crash", sink);
    } catch (const std::runtime_error &e) {
        std::string msg = e.what();
        if (msg.find("status 5") != std::string::npos) caught_method_fail = true;
    }
    assert(caught_method_fail);
    assert(acct.balance() == 1500); // unmutated & NOT stuck .Busy!
    sink.panic_next = false;

    auto recovered = acct.deposit_audited(100, "after-crash", sink);
    assert(recovered == "cpp:Bob:100|bal=1600");
    assert(acct.balance() == 1600);

    // Zero-polling async, typed async errors, structured cancellation, push streams & watch
    {
        auto quote = ledger::fetch_quote_async("ETH", 5).get();
        assert(quote == "QUOTE:ETH@5ms");

        bool caught_async_err = false;
        try {
            (void)ledger::fetch_quote_async("", 0).get();
        } catch (const ledger::LedgerError &e) {
            assert(e.tag == ledger::LedgerError::Tag::InvalidAmount);
            caught_async_err = true;
        }
        assert(caught_async_err);

        auto t0 = std::chrono::steady_clock::now();
        auto slow_task = ledger::fetch_quote_async("SLOW", 10000);
        std::thread canceller([&]() {
            std::this_thread::sleep_for(std::chrono::milliseconds(25));
            slow_task.cancel();
        });
        bool caught_cancel = false;
        try {
            (void)slow_task.get();
        } catch (const ledger::CancelledError &) {
            caught_cancel = true;
        }
        canceller.join();
        assert(caught_cancel);
        auto elapsed_ms = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - t0).count();
        assert(elapsed_ms < 2000);

        // Bounded push stream (capacity=2, count=5 -> exercises real backpressure)
        auto stream = ledger::stream_ticks("BTC", 5, 0, 2);
        std::vector<ledger::Candle> got;
        while (auto item = stream.next()) {
            got.push_back(*item);
        }
        assert(got.size() == 5);
        assert(got[0].ts == 1 && got[4].ts == 5);

        // Drop-while-in-flight RAII destructor teardown
        auto t1 = std::chrono::steady_clock::now();
        {
            auto long_stream = ledger::stream_ticks("LONG", 1000, 50, 2);
            auto first = long_stream.next();
            assert(first.has_value() && first->ts == 1);
        }
        auto drop_ms = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - t1).count();
        assert(drop_ms < 2000);

        // Observable push watch wakes blocked watcher immediately on deposit
        auto watcher = acct.watch();
        uint64_t pushed_rev = 0;
        std::thread wth([&]() { pushed_rev = watcher.wait_next(); });
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
        assert(acct.deposit(50, "cpp-watch") == 1650);
        wth.join();
        assert(pushed_rev > 0);
        watcher.close();
    }

    // Intentional Blood traps propagate as catchable ledger::PlasmaTrapError (zero host crash)
    {
        ledger::ThreadGuard guard;
        bool caught_ov = false;
        try {
            (void)ledger::add_cents(std::numeric_limits<int64_t>::max(), 1);
        } catch (const ledger::PlasmaTrapError &e) {
            assert(e.code() != 0);
            assert(e.trap_message().find("integer_overflow") != std::string::npos);
            caught_ov = true;
        }
        assert(caught_ov);

        bool caught_req = false;
        try {
            (void)ledger::checked_positive(0);
        } catch (const ledger::PlasmaTrapError &e) {
            assert(e.code() != 0);
            assert(e.trap_message().find("requires_violation") != std::string::npos);
            caught_req = true;
        }
        assert(caught_req);
        assert(ledger::checked_positive(7) == 7);

        bool caught_bc = false;
        try {
            (void)acct.note_at(999);
        } catch (const ledger::PlasmaTrapError &e) {
            assert(e.code() != 0);
            assert(e.trap_message().find("bounds_check") != std::string::npos);
            caught_bc = true;
        }
        assert(caught_bc);
        // Handle survives read-only trap cleanly
        assert(acct.note_at(0) == "payroll");
        assert(!ledger::last_trap().has_value());

        // Cross-thread async worker trap propagates cleanly as PlasmaTrapError (no hang!)
        bool caught_async_trap = false;
        try {
            (void)ledger::fetch_quote_async("__TRAP__", 0).get();
        } catch (const ledger::PlasmaTrapError &e) {
            assert(e.code() == 1);
            assert(e.trap_message().find("integer_overflow") != std::string::npos);
            caught_async_trap = true;
        }
        assert(caught_async_trap);

        // Cross-thread StreamSink worker trap delivers buffered frames first, then throws PlasmaTrapError
        auto trap_stream = ledger::stream_ticks("__TRAP__", 2, 0, 4);
        std::vector<int64_t> seen_ts;
        bool caught_stream_trap = false;
        try {
            while (auto item = trap_stream.next()) {
                seen_ts.push_back(item->ts);
            }
        } catch (const ledger::PlasmaTrapError &e) {
            assert(e.code() == 1);
            assert(e.trap_message().find("integer_overflow") != std::string::npos);
            caught_stream_trap = true;
        }
        assert(seen_ts.size() == 2 && seen_ts[0] == 1 && seen_ts[1] == 2);
        assert(caught_stream_trap);

        // Service-method mutating trap poisons handle -> status 8 (NOT status 4) + clean RAII drop
        {
            auto doomed = ledger::Ledger::create("DoomedSvc", 100);
            bool caught_svc_trap = false;
            try {
                (void)doomed.deposit_audited(std::numeric_limits<int64_t>::max(), "ov", sink);
            } catch (const ledger::PlasmaTrapError &e) {
                assert(e.code() == 1 && e.trap_message().find("integer_overflow") != std::string::npos);
                caught_svc_trap = true;
            }
            assert(caught_svc_trap);

            bool caught_poison = false;
            try {
                (void)doomed.deposit(1, "after");
            } catch (const std::runtime_error &e) {
                std::string msg = e.what();
                if (msg.find("status 8") != std::string::npos) caught_poison = true;
            }
            assert(caught_poison);
        }

        // Nested ThreadGuard + explicit unregister + re-entry must never double-leave
        {
            ledger::ThreadGuard nested;
            assert(ledger::checked_positive(3) == 3);
        }
        ledger::unregister_current_thread();
        assert(ledger::checked_positive(4) == 4);
    }

    std::cout << "PASS: C++23 live test (with services, zero-polling async, cancel, push streams, watch & trap firewall)!\n";
    return 0;
}
