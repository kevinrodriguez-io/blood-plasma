#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "ledger.h"

typedef struct {
    int64_t fee_calls;
    int64_t tx_calls;
    int fail_mode;
    int crash_mode;
    int big_reply;
    ledger_Ledger_handle reentrant_handle;
    uint32_t reentrant_status;
    const ledger_AuditSink_vtable *self_vt;
} c_audit_ctx;

static void write_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static uint32_t read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void write_i64_le(uint8_t *p, int64_t v) {
    uint64_t u = (uint64_t)v;
    for (int i = 0; i < 8; i++) p[i] = (uint8_t)((u >> (i * 8)) & 0xffu);
}

static int64_t read_i64_le(const uint8_t *p) {
    uint64_t u = 0;
    for (int i = 0; i < 8; i++) u |= ((uint64_t)p[i]) << (i * 8);
    return (int64_t)u;
}

static void write_u64_le(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 8; i++) p[i] = (uint8_t)((v >> (i * 8)) & 0xffu);
}

static double read_f64_le(const uint8_t *p) {
    uint64_t u = 0;
    for (int i = 0; i < 8; i++) u |= ((uint64_t)p[i]) << (i * 8);
    double d = 0.0;
    memcpy(&d, &u, sizeof(d));
    return d;
}

static double monotonic_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static void sleep_ms(long ms) {
    struct timespec req = { .tv_sec = ms / 1000, .tv_nsec = (ms % 1000) * 1000000L };
    nanosleep(&req, NULL);
}

static void *cancel_async_thread(void *arg) {
    uint64_t h = *(uint64_t *)arg;
    sleep_ms(25);
    assert(ledger_async_cancel(h) == 1u);
    return NULL;
}

typedef struct {
    ledger_Ledger_handle h;
    uint64_t rev;
} watch_arg;

static void *watch_thread(void *arg) {
    watch_arg *wa = (watch_arg *)arg;
    wa->rev = ledger_watch_next(wa->h);
    return NULL;
}

static int64_t c_fee_override(uint64_t ctx_raw, int64_t amount_cents) {
    c_audit_ctx *ctx = (c_audit_ctx *)(uintptr_t)ctx_raw;
    ctx->fee_calls += 1;
    return amount_cents / 20; /* 5% host fee override */
}

static uint32_t c_on_tx(
    uint64_t ctx_raw,
    const uint8_t *in_ptr,
    size_t in_len,
    uint8_t *out_ptr,
    size_t out_cap,
    uint64_t *out_written,
    uint64_t *out_handle
) {
    c_audit_ctx *ctx = (c_audit_ctx *)(uintptr_t)ctx_raw;
    ctx->tx_calls += 1;

    assert(in_len >= 4);
    uint32_t slen = read_u32_le(in_ptr);
    assert(in_len == 4 + slen + 8);
    int64_t delta = read_i64_le(in_ptr + 4 + slen);

    /* Optional re-entrancy probe against the same checked-out Ledger handle */
    if (ctx->reentrant_handle != 0) {
        uint8_t sub_in[16];
        write_i64_le(sub_in, 1);
        write_u32_le(sub_in + 8, 2);
        sub_in[12] = 'r'; sub_in[13] = 'e';
        uint8_t sub_out[64];
        uint64_t sub_w = 0, sub_h = 0;
        ledger_Ledger_handle h = ctx->reentrant_handle;
        ctx->reentrant_handle = 0;
        ctx->reentrant_status = ledger_ledger_deposit_audited(
            h, ctx->self_vt, sub_in, 14, sub_out, sizeof(sub_out), &sub_w, &sub_h
        );
    }

    if (ctx->crash_mode) {
        *out_written = 0;
        *out_handle = 0;
        return PLASMA_STATUS_CALLBACK_FAILED;
    }

    if (ctx->fail_mode) {
        /* Return Err(LedgerError.InsufficientFunds { available: 100, requested: delta }) */
        assert(out_cap >= 21);
        out_ptr[0] = 1;
        write_u32_le(out_ptr + 1, LEDGER_LEDGER_ERROR_INSUFFICIENT_FUNDS);
        write_i64_le(out_ptr + 5, 100);
        write_i64_le(out_ptr + 13, delta);
        *out_written = 21;
        *out_handle = 0;
        return PLASMA_STATUS_OK;
    }

    if (ctx->big_reply) {
        /* > 5 KiB reply exercises reverse spill buffer via ledger_buf_create */
        size_t payload_len = 5000;
        size_t total = 1 + 4 + payload_len;
        uint8_t *buf = (uint8_t *)malloc(total);
        assert(buf != NULL);
        buf[0] = 0;
        write_u32_le(buf + 1, (uint32_t)payload_len);
        memset(buf + 5, 'Z', payload_len);
        *out_written = (uint64_t)total;
        *out_handle = ledger_buf_create(buf, total);
        free(buf);
        return PLASMA_STATUS_OK;
    }

    char receipt[128];
    int n = snprintf(receipt, sizeof(receipt), "c-ok:%.*s:%lld", (int)slen, (const char *)(in_ptr + 4), (long long)delta);
    assert(n > 0 && (size_t)(1 + 4 + n) <= out_cap);
    out_ptr[0] = 0;
    write_u32_le(out_ptr + 1, (uint32_t)n);
    memcpy(out_ptr + 5, receipt, (size_t)n);
    *out_written = (uint64_t)(5 + n);
    *out_handle = 0;
    return PLASMA_STATUS_OK;
}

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

    /* Bidirectional service call via C11 vtable */
    c_audit_ctx ctx = { 0 };
    ledger_AuditSink_vtable vt = {
        .ctx = (uint64_t)(uintptr_t)&ctx,
        .drop_fn = NULL,
        .fn_fee_override = c_fee_override,
        .fn_on_tx = c_on_tx,
    };
    ctx.self_vt = &vt;

    /* 1. Normal audited_transfer (Direct fee_override + Wire on_tx) */
    uint8_t in_buf[64];
    write_u32_le(in_buf, 3);
    memcpy(in_buf + 4, "Ada", 3);
    write_i64_le(in_buf + 7, 1000);
    uint8_t out_buf[4096];
    uint64_t written = 0, spill = 0;
    assert(ledger_audited_transfer(&vt, in_buf, 15, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && out_buf[0] == 0);
    uint32_t rlen = read_u32_le(out_buf + 1);
    assert(rlen == strlen("c-ok:Ada:950|net=950|fee=50"));
    assert(memcmp(out_buf + 5, "c-ok:Ada:950|net=950|fee=50", rlen) == 0);
    assert(ctx.fee_calls == 1 && ctx.tx_calls == 1);

    /* 2. Typed error propagation from C service back into Blood fails { LedgerError } */
    ctx.fail_mode = 1;
    assert(ledger_audited_transfer(&vt, in_buf, 15, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && out_buf[0] == 1);
    assert(read_u32_le(out_buf + 1) == LEDGER_LEDGER_ERROR_INSUFFICIENT_FUNDS);
    assert(read_i64_le(out_buf + 5) == 100);
    assert(read_i64_le(out_buf + 13) == 950);
    ctx.fail_mode = 0;

    /* 3. Reverse spill (> 4 KiB) from C service back into Blood -> forward spill out to C */
    ctx.big_reply = 1;
    assert(ledger_audited_transfer(&vt, in_buf, 15, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill != 0 && written > 5000);
    uint8_t *big_out = (uint8_t *)malloc((size_t)written);
    assert(big_out != NULL);
    assert(ledger_buf_drain(spill, big_out, (size_t)written) == written);
    assert(big_out[0] == 0 && read_u32_le(big_out + 1) > 5000);
    free(big_out);
    ctx.big_reply = 0;

    /* 4. Stateful Ledger.deposit_audited + live PLASMA_STATUS_REENTRANT (4) protection */
    assert(ledger_ledger_new(in_buf, 15, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
    assert(out_buf[0] == 0);
    ledger_Ledger_handle h = (ledger_Ledger_handle)read_i64_le(out_buf + 1);
    ctx.reentrant_handle = h;
    uint8_t dep_in[32];
    write_i64_le(dep_in, 250);
    write_u32_le(dep_in + 8, 5);
    memcpy(dep_in + 12, "audit", 5);
    assert(ledger_ledger_deposit_audited(h, &vt, dep_in, 17, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
    assert(ctx.reentrant_status == PLASMA_STATUS_REENTRANT);
    assert(out_buf[0] == 0);
    assert(ledger_ledger_balance(h) == 1250);

    /* 5. Callback failure inside stateful method restores handle (no leak, no permanent .Busy!) */
    ctx.crash_mode = 1;
    assert(ledger_ledger_deposit_audited(h, &vt, dep_in, 17, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_CALLBACK_FAILED);
    assert(ledger_ledger_balance(h) == 1250); /* unmutated & NOT poisoned */
    ctx.crash_mode = 0;
    assert(ledger_ledger_deposit_audited(h, &vt, dep_in, 17, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
    assert(out_buf[0] == 0);
    assert(ledger_ledger_balance(h) == 1500);

    /* 6. Zero-polling async completion, structured cancellation (10s sleep -> < 1s),
          bounded push stream backpressure, drop-while-in-flight, and Observable watch */
    {
        uint8_t q_in[32];
        write_u32_le(q_in, 3);
        memcpy(q_in + 4, "BTC", 3);
        write_u64_le(q_in + 7, 5);
        uint64_t ah = ledger_fetch_quote_async_start(q_in, 15);
        assert(ah != 0);
        uint64_t aw = 0, asp = 0;
        assert(ledger_async_await(ah, out_buf, sizeof(out_buf), &aw, &asp) == PLASMA_STATUS_OK);
        assert(asp == 0 && out_buf[0] == 0);
        uint32_t qlen = read_u32_le(out_buf + 1);
        assert(qlen == strlen("QUOTE:BTC@5ms") && memcmp(out_buf + 5, "QUOTE:BTC@5ms", qlen) == 0);

        /* Concurrent cancellation of 10,000ms Blood sleep wakes immediately */
        write_u64_le(q_in + 7, 10000);
        double t0 = monotonic_sec();
        uint64_t ch = ledger_fetch_quote_async_start(q_in, 15);
        assert(ch != 0);
        pthread_t ct;
        assert(pthread_create(&ct, NULL, cancel_async_thread, &ch) == 0);
        uint32_t cst = ledger_async_await(ch, out_buf, sizeof(out_buf), &aw, &asp);
        pthread_join(ct, NULL);
        assert(cst == PLASMA_STATUS_CANCELLED && aw == 0 && asp == 0);
        assert(monotonic_sec() - t0 < 2.0);

        /* Bounded push stream (capacity=2, count=5 -> exercises real backpressure) */
        uint8_t s_in[32];
        write_u32_le(s_in, 3);
        memcpy(s_in + 4, "BTC", 3);
        write_u32_le(s_in + 7, 5);
        write_u64_le(s_in + 11, 0);
        uint64_t sub = ledger_stream_ticks_subscribe(s_in, 19, 2u);
        assert(sub != 0);
        int count = 0;
        while (1) {
            uint32_t pst = ledger_stream_next(sub, out_buf, sizeof(out_buf), &aw, &asp);
            if (pst == PLASMA_STREAM_POLL_CLOSED) break;
            assert(pst == PLASMA_STREAM_POLL_ITEM && asp == 0 && aw == 24);
            count++;
            assert(read_i64_le(out_buf) == count);
            assert(fabs(read_f64_le(out_buf + 8) - (100.0 + (double)(count - 1))) < 1e-9);
        }
        assert(count == 5);
        assert(ledger_stream_free(sub) == 1u);

        /* Drop-while-in-flight: long stream cancelled cleanly after 1 item */
        write_u32_le(s_in + 7, 1000);
        write_u64_le(s_in + 11, 50);
        t0 = monotonic_sec();
        uint64_t lsub = ledger_stream_ticks_subscribe(s_in, 19, 2u);
        assert(lsub != 0);
        assert(ledger_stream_next(lsub, out_buf, sizeof(out_buf), &aw, &asp) == PLASMA_STREAM_POLL_ITEM);
        assert(ledger_stream_close(lsub) == 1u);
        assert(ledger_stream_free(lsub) == 1u);
        assert(monotonic_sec() - t0 < 2.0);

        /* Observable push watch wakes blocked thread immediately on Ledger.deposit */
        uint64_t wh = ledger_ledger_watch(h);
        assert(wh != 0);
        watch_arg wa = { .h = wh, .rev = 0 };
        pthread_t wt;
        assert(pthread_create(&wt, NULL, watch_thread, &wa) == 0);
        sleep_ms(10);
        assert(ledger_ledger_deposit(h, dep_in, 17, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
        pthread_join(wt, NULL);
        assert(wa.rev > 0);
        assert(ledger_ledger_unwatch(h, wh) == 1u);
    }

    /* 7. Blood trap firewall propagation (integer_overflow, requires_violation, bounds_check)
          and explicit thread lifecycle hooks */
    {
        assert(blood_thread_enter() == 0);
        assert(blood_last_trap_code() == 0);

        /* integer_overflow on Tier 0 direct register call */
        (void)ledger_add_cents(INT64_MAX, 1);
        assert(blood_last_trap_code() != 0);
        const char *ov_msg = blood_last_trap_msg();
        assert(ov_msg != NULL && strstr(ov_msg, "integer_overflow") != NULL);

        /* requires_violation on Tier 0 direct call */
        (void)ledger_checked_positive(0);
        assert(blood_last_trap_code() != 0);
        const char *req_msg = blood_last_trap_msg();
        assert(req_msg != NULL && strstr(req_msg, "requires_violation") != NULL);

        /* Recovery: subsequent valid call clears trap state */
        assert(ledger_checked_positive(42) == 42);
        assert(blood_last_trap_code() == 0);

        /* bounds_check on Tier 2 object method leaves object alive and usable */
        uint8_t idx_in[8];
        write_u64_le(idx_in, 999);
        uint64_t nw = 0, nsp = 0;
        (void)ledger_ledger_note_at(h, idx_in, 8, out_buf, sizeof(out_buf), &nw, &nsp);
        assert(blood_last_trap_code() != 0);
        const char *bc_msg = blood_last_trap_msg();
        assert(bc_msg != NULL && strstr(bc_msg, "bounds_check") != NULL);

        /* Valid read recovers cleanly */
        write_u64_le(idx_in, 0);
        assert(ledger_ledger_note_at(h, idx_in, 8, out_buf, sizeof(out_buf), &nw, &nsp) == PLASMA_STATUS_OK);
        assert(blood_last_trap_code() == 0 && nsp == 0);
        uint32_t note_len = read_u32_le(out_buf);
        assert(note_len == 5 && memcmp(out_buf + 4, "audit", 5) == 0);

        /* Cross-thread async worker trap propagates into caller TLS without hanging */
        uint8_t trap_q[32];
        write_u32_le(trap_q, 8);
        memcpy(trap_q + 4, "__TRAP__", 8);
        write_u64_le(trap_q + 12, 0);
        double t_at = monotonic_sec();
        uint64_t tah = ledger_fetch_quote_async_start(trap_q, 20);
        assert(tah != 0);
        uint64_t taw = 0, tasp = 0;
        (void)ledger_async_await(tah, out_buf, sizeof(out_buf), &taw, &tasp);
        assert(blood_last_trap_code() == 1);
        assert(strstr(blood_last_trap_msg(), "integer_overflow") != NULL);
        assert(monotonic_sec() - t_at < 2.0);
        assert(ledger_checked_positive(5) == 5);
        assert(blood_last_trap_code() == 0);

        /* Cross-thread StreamSink producer trap delivers buffered items first, then propagates trap */
        uint8_t trap_s[32];
        write_u32_le(trap_s, 8);
        memcpy(trap_s + 4, "__TRAP__", 8);
        write_u32_le(trap_s + 12, 2);
        write_u64_le(trap_s + 16, 0);
        double t_st = monotonic_sec();
        uint64_t tsub = ledger_stream_ticks_subscribe(trap_s, 24, 4u);
        assert(tsub != 0);
        int tcount = 0;
        while (1) {
            uint32_t pst = ledger_stream_next(tsub, out_buf, sizeof(out_buf), &taw, &tasp);
            if (blood_last_trap_code() != 0) {
                assert(blood_last_trap_code() == 1);
                assert(strstr(blood_last_trap_msg(), "integer_overflow") != NULL);
                break;
            }
            assert(pst == PLASMA_STREAM_POLL_ITEM && tasp == 0 && taw == 24);
            tcount++;
            assert(read_i64_le(out_buf) == tcount);
        }
        assert(tcount == 2);
        assert(ledger_stream_free(tsub) == 1u);
        assert(monotonic_sec() - t_st < 2.0);
        assert(ledger_checked_positive(6) == 6);
        assert(blood_last_trap_code() == 0);

        /* Mutating trap + service-method trap poison handle cleanly -> PLASMA_STATUS_POISONED (8) + clean drop */
        uint8_t doomed_in[32];
        write_u32_le(doomed_in, 6);
        memcpy(doomed_in + 4, "Doomed", 6);
        write_i64_le(doomed_in + 10, 100);
        assert(ledger_ledger_new(doomed_in, 18, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
        ledger_Ledger_handle h_mut = (ledger_Ledger_handle)read_i64_le(out_buf + 1);
        uint8_t ov_dep[32];
        write_i64_le(ov_dep, INT64_MAX);
        write_u32_le(ov_dep + 8, 2);
        ov_dep[12] = 'o'; ov_dep[13] = 'v';
        (void)ledger_ledger_deposit(h_mut, ov_dep, 14, out_buf, sizeof(out_buf), &written, &spill);
        assert(blood_last_trap_code() == 1 && strstr(blood_last_trap_msg(), "integer_overflow") != NULL);
        assert(ledger_ledger_deposit(h_mut, dep_in, 17, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_POISONED);
        assert(ledger_ledger_note_at(h_mut, idx_in, 8, out_buf, sizeof(out_buf), &nw, &nsp) == PLASMA_STATUS_POISONED);
        assert(ledger_ledger_drop(h_mut) == 1u);

        assert(ledger_ledger_new(doomed_in, 18, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
        ledger_Ledger_handle h_svc = (ledger_Ledger_handle)read_i64_le(out_buf + 1);
        (void)ledger_ledger_deposit_audited(h_svc, &vt, ov_dep, 14, out_buf, sizeof(out_buf), &written, &spill);
        assert(blood_last_trap_code() == 1 && strstr(blood_last_trap_msg(), "integer_overflow") != NULL);
        assert(ledger_ledger_deposit_audited(h_svc, &vt, dep_in, 17, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_POISONED);
        assert(ledger_ledger_note_at(h_svc, idx_in, 8, out_buf, sizeof(out_buf), &nw, &nsp) == PLASMA_STATUS_POISONED);
        assert(ledger_ledger_drop(h_svc) == 1u);

        /* Read-only trap leaves reads working, mutators/services return STATUS_POISONED (8)
           without busy-spin, without cascade-poisoning cell, and without stuck STATUS_REENTRANT (4) */
        assert(ledger_ledger_new(doomed_in, 18, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
        ledger_Ledger_handle h_ro = (ledger_Ledger_handle)read_i64_le(out_buf + 1);
        assert(ledger_ledger_deposit(h_ro, dep_in, 17, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_OK);
        write_u64_le(idx_in, 999);
        (void)ledger_ledger_note_at(h_ro, idx_in, 8, out_buf, sizeof(out_buf), &nw, &nsp);
        assert(blood_last_trap_code() == 4 && strstr(blood_last_trap_msg(), "bounds_check") != NULL);
        write_u64_le(idx_in, 0);
        assert(ledger_ledger_note_at(h_ro, idx_in, 8, out_buf, sizeof(out_buf), &nw, &nsp) == PLASMA_STATUS_OK);
        assert(ledger_ledger_deposit(h_ro, dep_in, 17, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_POISONED);
        assert(ledger_ledger_deposit_audited(h_ro, &vt, dep_in, 17, out_buf, sizeof(out_buf), &written, &spill) == PLASMA_STATUS_POISONED);
        /* Reads STILL succeed after mutator & service calls saw STATUS_POISONED (zero poison-cascade!) */
        assert(ledger_ledger_note_at(h_ro, idx_in, 8, out_buf, sizeof(out_buf), &nw, &nsp) == PLASMA_STATUS_OK);
        assert(ledger_ledger_drop(h_ro) == 1u);
    }

    assert(ledger_ledger_drop(h) == 1u);
    blood_thread_leave();

    printf("PASS: C11 live test (with services, zero-polling async, cancel, push streams, watch & trap firewall)!\n");
    return 0;
}
