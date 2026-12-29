#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "ledger.h"

int main(void) {
    assert(ledger_abi_hash() == LEDGER_PLASMA_ABI_HASH);
    assert(ledger_wire_version() == 1u);
    assert(ledger_add_cents(150, 275) == 425);
    assert(ledger_fee_bps(10000, 25) == 25);

    ledger_Candle candles[2] = {
        { .ts = 1, .open = 10.0, .close = 12.5 },
        { .ts = 2, .open = 12.5, .close = 15.0 },
    };
    assert(fabs(ledger_candle_mid(candles[0]) - 11.25) < 1e-9);
    assert(fabs(ledger_sum_candles(candles, 2) - 5.0) < 1e-9);

    printf("PASS: C11 live test against Blood arm64 dylib!\n");
    return 0;
}
