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

static uint32_t read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void write_u64_le(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 8; i++) p[i] = (uint8_t)((v >> (i * 8)) & 0xffu);
}

static uint64_t read_u64_le(const uint8_t *p) {
    uint64_t u = 0;
    for (int i = 0; i < 8; i++) u |= ((uint64_t)p[i]) << (i * 8);
    return u;
}

/* End-to-end wire decode of BenchSnapshot matching Rust/Swift/Go/C#/Kotlin work */
static uint64_t decode_snapshot_checksum(const uint8_t *buf, size_t len) {
    size_t pos = 0;
    if (len < 12) return 0;
    uint64_t id = read_u64_le(buf + pos); pos += 8;
    uint32_t owner_len = read_u32_le(buf + pos); pos += 4;
    if (pos + owner_len + 12 > len) return 0;
    uint64_t acc = id + owner_len + buf[pos];
    pos += owner_len;
    uint64_t bal = read_u64_le(buf + pos); pos += 8;
    acc ^= bal;
    uint32_t n_tags = read_u32_le(buf + pos); pos += 4;
    for (uint32_t i = 0; i < n_tags; i++) {
        if (pos + 4 > len) return 0;
        uint32_t tlen = read_u32_le(buf + pos); pos += 4;
        if (pos + tlen > len) return 0;
        acc += tlen + (tlen > 0 ? buf[pos] : 0u);
        pos += tlen;
    }
    if (pos + 1 <= len && buf[pos++] != 0 && pos + 4 <= len) {
        uint32_t nlen = read_u32_le(buf + pos); pos += 4;
        if (pos + nlen <= len) acc += nlen;
    }
    return acc;
}

static void report_json(const char *bench, double *samples, int n) {
    qsort(samples, (size_t)n, sizeof(double), cmp_double);
    double med = samples[n / 2];
    int p95_idx = (n * 95) / 100;
    if (p95_idx >= n) p95_idx = n - 1;
    double p95 = samples[p95_idx];
    double ops = med > 0.0 ? 1e9 / med : 0.0;
    printf("{\"lang\":\"c11\",\"bench\":\"%s\",\"median_ns\":%.3f,\"p95_ns\":%.3f,\"ops_per_sec\":%.1f}\n",
           bench, med, p95, ops);
}

#define RUN_BENCH(NAME, ITERS, BODY) do { \
    const int _samples = 21; \
    double _vals[21]; \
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

    plasma_bench_SoaCandleBook_handle book10k = plasma_bench_soa_candle_book_new(10000u);

    int64_t acc = 0;
    RUN_BENCH("tier0_add_cents", 1000000, {
        acc = plasma_bench_add_cents(acc, 7);
    });
    g_sink_i64 = acc;

    double facc = 0.0;
    RUN_BENCH("tier1_pod_1k", 10000, {
        facc += plasma_bench_sum_candles(c1k, 1000);
    });
    RUN_BENCH("tier1_pod_10k", 1500, {
        facc += plasma_bench_sum_candles(c10k, 10000);
    });
    RUN_BENCH("tier1_soa_1k", 10000, {
        facc += plasma_bench_sum_soa_columns(open1k, 1000, close1k, 1000);
    });
    RUN_BENCH("tier1_soa_10k", 1500, {
        facc += plasma_bench_sum_soa_columns(open10k, 10000, close10k, 10000);
    });
    RUN_BENCH("tier1_soa_book_10k", 1500, {
        facc += plasma_bench_soa_candle_book_sum_spread(book10k);
    });
    g_sink_f64 = facc;

    /* End-to-end Tier 2: encode input, call Blood, allocate & decode output */
    const char *src_str = "blood-plasma-ffi";
    size_t src_len = strlen(src_str);
    uint8_t scratch[4096];
    uint64_t written = 0, spill = 0, uacc = 0;
    RUN_BENCH("tier2_small_str", 25000, {
        uint8_t s_in[24];
        write_u32_le(s_in, (uint32_t)src_len);
        memcpy(s_in + 4, src_str, src_len);
        (void)plasma_bench_echo_small_str(s_in, 4 + src_len, scratch, sizeof(scratch), &written, &spill);
        if (spill == 0 && written >= 4) {
            uint32_t sl = read_u32_le(scratch);
            char *out_s = (char *)malloc((size_t)sl + 1);
            if (out_s) {
                memcpy(out_s, scratch + 4, sl);
                out_s[sl] = '\0';
                uacc += sl + (uint8_t)out_s[0];
                free(out_s);
            }
        }
    });

    RUN_BENCH("tier2_snapshot", 12000, {
        uint8_t id_in[8];
        write_u64_le(id_in, 42ull);
        (void)plasma_bench_build_snapshot(id_in, 8, scratch, sizeof(scratch), &written, &spill);
        if (spill == 0) {
            uacc += decode_snapshot_checksum(scratch, (size_t)written);
        } else {
            uint8_t *tmp = (uint8_t *)malloc((size_t)written);
            if (tmp) {
                (void)plasma_bench_buf_drain(spill, tmp, (size_t)written);
                uacc += decode_snapshot_checksum(tmp, (size_t)written);
                free(tmp);
            }
        }
    });

    RUN_BENCH("tier2_spill_64k", 1000, {
        uint8_t sp_in[4];
        write_u32_le(sp_in, 65536u);
        (void)plasma_bench_build_spill_payload(sp_in, 4, scratch, sizeof(scratch), &written, &spill);
        if (spill != 0) {
            uint8_t *tmp = (uint8_t *)malloc((size_t)written + 1);
            if (tmp) {
                uint64_t got = plasma_bench_buf_drain(spill, tmp, (size_t)written);
                uint32_t sl = got >= 4 ? read_u32_le(tmp) : 0u;
                uacc += sl + (got > 4 ? tmp[4] : 0u);
                free(tmp);
            }
        } else {
            uacc += written;
        }
    });
    g_sink_u64 = uacc;

    plasma_bench_soa_candle_book_drop(book10k);
    free(c1k); free(c10k); free(open1k); free(close1k); free(open10k); free(close10k);
    return 0;
}
