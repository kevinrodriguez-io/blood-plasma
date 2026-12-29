#include <cassert>
#include <cmath>
#include <iostream>
#include <vector>
#include "ledger.hpp"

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

    std::cout << "PASS: C++23 live test against Blood arm64 dylib!\n";
    return 0;
}
