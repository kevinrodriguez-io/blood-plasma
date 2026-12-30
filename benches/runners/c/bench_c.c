#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "plasma_bench.h"

static inline uint64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

static int cmp_double(const void *a, const void *b) {
    double da = *(const double *)a, db = *(const double *)b;
    return (da > db) - (da < db);
}

static volatile int64_t g_sink_i64 = 0;
static volatile double g_sink_f64 = 0.0;
static volatile uint64_t g_sink_u64 = 0;

static void write_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static void write_u64_le(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 8; i++) p[i] = (uint8_t)((v >> (i * 8)) & 0xffu);
}

static void report_json(const char *bench, double *samples, int n) {
    qsort(samples, (size_t)n, sizeof(double), cmp_double);
    double med = samples[n / 2];
    double p95 = samples[(n * 95) / 100];
    double ops = med > 0.0 ? 1e9 / med : 0.0;
    printf("{\"lang\":\"c11\",\"bench\":\"%s\",\"median_ns\":%.3f,\"p95_ns\":%.3f,\"ops_per_sec\":%.1f}\n",
           bench, med, p95, ops);
}

#define RUN_BENCH(NAME, ITERS, BODY) do { \
    const int _samples = 9; \
    double _vals[9]; \
    for (int _w = 0; _w < 2; _w++) { \
        for (int _i = 0; _i < (ITERS) / 4 + 1; _i++) { BODY; } \
    } \
    for (int _s = 0; _s < _samples; _s++) { \
        uint64_t _t0 = now_ns(); \
        for (int _i = 0; _i < (ITERS); _i++) { BODY; } \
        uint64_t _dt = now_ns() - _t0; \
        _vals[_s] = (double)_dt / (double)(ITERS); \
    } \
    report_json((NAME), _vals, _samples); \
} while (0)

int main(void) {
    if (plasma_bench_abi_hash() != PLASMA_BENCH_PLASMA_ABI_HASH) return 1;

    /* Prepare AoS & SoA buffers */
    plasma_bench_BenchCandle *c1k = (plasma_bench_BenchCandle *)malloc(1000 * sizeof(*c1k));
    plasma_bench_BenchCandle *c10k = (plasma_bench_BenchCandle *)malloc(10000 * sizeof(*c10k));
    double *open1k = (double *)malloc(1000 * sizeof(double));
    double *close1k = (double *)malloc(1000 * sizeof(double));
    double *open10k = (double *)malloc(10000 * sizeof(double));
    double *close10k = (double *)malloc(10000 * sizeof(double));
    for (int i = 0; i < 10000; i++) {
        double o = 100.0 + (double)i * 0.25;
        double cl = o + 0.5;
        c10k[i].ts = i; c10k[i].open = o; c10k[i].close = cl;
        open10k[i] = o; close10k[i] = cl;
        if (i < 1000) {
            c1k[i] = c10k[i];
            open1k[i] = o; close1k[i] = cl;
        }
    }

    plasma_bench_SoaCandleBook_handle book1k = plasma_bench_soa_candle_book_new(1000u);
    plasma_bench_SoaCandleBook_handle book10k = plasma_bench_soa_candle_book_new(10000u);

    /* Tier 0: add_cents */
    int64_t acc = 0;
    RUN_BENCH("tier0_add_cents", 2000000, {
        acc = plasma_bench_add_cents(acc, 7);
    });
    g_sink_i64 = acc;

    /* Tier 1: AoS 1,000 & 10,000 POD structs */
    double facc = 0.0;
    RUN_BENCH("tier1_pod_1k", 20000, {
        facc += plasma_bench_sum_candles(c1k, 1000);
    });
    RUN_BENCH("tier1_pod_10k", 3000, {
        facc += plasma_bench_sum_candles(c10k, 10000);
    });

    /* Tier 1: SoA column slice access (1k & 10k) + in-Blood std.SoA book */
    RUN_BENCH("tier1_soa_1k", 20000, {
        facc += plasma_bench_sum_soa_columns(open1k, 1000, close1k, 1000);
    });
    RUN_BENCH("tier1_soa_10k", 3000, {
        facc += plasma_bench_sum_soa_columns(open10k, 10000, close10k, 10000);
    });
    RUN_BENCH("tier1_soa_book_10k", 3000, {
        facc += plasma_bench_soa_candle_book_sum_spread(book10k);
    });
    g_sink_f64 = facc;

    /* Tier 2: small string (16B) */
    uint8_t s_in[20];
    write_u32_le(s_in, 16u);
    memcpy(s_in + 4, "blood-plasma-ffi", 16);
    uint8_t scratch[4096];
    uint64_t written = 0, spill = 0, uacc = 0;
    RUN_BENCH("tier2_small_str", 50000, {
        (void)plasma_bench_echo_small_str(s_in, 20, scratch, sizeof(scratch), &written, &spill);
        uacc += written;
    });

    /* Tier 2: medium snapshot struct */
    uint8_t id_in[8];
    write_u64_le(id_in, 42ull);
    RUN_BENCH("tier2_snapshot", 20000, {
        (void)plasma_bench_build_snapshot(id_in, 8, scratch, sizeof(scratch), &written, &spill);
        uacc += written;
    });

    /* Tier 2: 64 KiB spill payload */
    uint8_t sp_in[4];
    write_u32_le(sp_in, 65536u);
    uint8_t *big = (uint8_t *)malloc(70000);
    RUN_BENCH("tier2_spill_64k", 2000, {
        (void)plasma_bench_build_spill_payload(sp_in, 4, scratch, sizeof(scratch), &written, &spill);
        if (spill != 0) {
            uacc += plasma_bench_buf_drain(spill, big, (size_t)written);
        } else {
            uacc += written;
        }
    });
    g_sink_u64 = uacc;

    plasma_bench_soa_candle_book_drop(book1k);
    plasma_bench_soa_candle_book_drop(book10k);
    free(big); free(c1k); free(c10k); free(open1k); free(close1k); free(open10k); free(close10k);
    return 0;
}
