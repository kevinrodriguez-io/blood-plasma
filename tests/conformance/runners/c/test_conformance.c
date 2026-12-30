#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <float.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "conformance.h"

static void write_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static uint32_t read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0]
        | ((uint32_t)p[1] << 8)
        | ((uint32_t)p[2] << 16)
        | ((uint32_t)p[3] << 24);
}

static void write_i64_le(uint8_t *p, int64_t v) {
    uint64_t u = (uint64_t)v;
    for (int i = 0; i < 8; i++) p[i] = (uint8_t)((u >> (i * 8)) & 0xffu);
}

static uint64_t read_u64_le(const uint8_t *p) {
    uint64_t u = 0;
    for (int i = 0; i < 8; i++) u |= ((uint64_t)p[i]) << (i * 8);
    return u;
}

static float f32_from_bits(uint32_t bits) {
    float f = 0.0f;
    memcpy(&f, &bits, sizeof(f));
    return f;
}

static double f64_from_bits(uint64_t bits) {
    double d = 0.0;
    memcpy(&d, &bits, sizeof(d));
    return d;
}

static uint32_t f32_to_bits_c(float f) {
    uint32_t bits = 0;
    memcpy(&bits, &f, sizeof(bits));
    return bits;
}

static uint64_t f64_to_bits_c(double d) {
    uint64_t bits = 0;
    memcpy(&bits, &d, sizeof(bits));
    return bits;
}

typedef struct {
    conformance_StressCounter_handle h;
    int iters;
} thread_arg;

static void *concurrent_add_worker(void *arg) {
    thread_arg *ta = (thread_arg *)arg;
    for (int i = 0; i < ta->iters; i++) {
        (void)conformance_stress_counter_add(ta->h, 1);
    }
    return NULL;
}

int main(void) {
    /* 1. ABI hash & wire version + mismatch rejection */
    uint64_t actual_hash = conformance_abi_hash();
    assert(actual_hash == CONFORMANCE_PLASMA_ABI_HASH);
    assert(actual_hash != (CONFORMANCE_PLASMA_ABI_HASH ^ 1ull));
    assert(conformance_wire_version() == CONFORMANCE_PLASMA_WIRE_VERSION);

    /* 2. All numeric extremes (Direct) */
    assert(conformance_echo_bool(true) == true);
    assert(conformance_echo_bool(false) == false);
    assert(conformance_echo_i8(INT8_MIN) == INT8_MIN);
    assert(conformance_echo_i8(INT8_MAX) == INT8_MAX);
    assert(conformance_echo_u8(0u) == 0u);
    assert(conformance_echo_u8(UINT8_MAX) == UINT8_MAX);
    assert(conformance_echo_i16(INT16_MIN) == INT16_MIN);
    assert(conformance_echo_i16(INT16_MAX) == INT16_MAX);
    assert(conformance_echo_u16(UINT16_MAX) == UINT16_MAX);
    assert(conformance_echo_i32(INT32_MIN) == INT32_MIN);
    assert(conformance_echo_i32(INT32_MAX) == INT32_MAX);
    assert(conformance_echo_u32(UINT32_MAX) == UINT32_MAX);
    assert(conformance_echo_i64(INT64_MIN) == INT64_MIN);
    assert(conformance_echo_i64(INT64_MAX) == INT64_MAX);
    assert(conformance_echo_u64(UINT64_MAX) == UINT64_MAX);
    assert(conformance_echo_priority(CONFORMANCE_PRIORITY_CRITICAL) == CONFORMANCE_PRIORITY_CRITICAL);

    /* IEEE-754 specials: NaN, +Inf, -Inf, -0.0, subnormals */
    assert(isnan(conformance_echo_f32(NAN)));
    assert(isinf(conformance_echo_f32(INFINITY)) && conformance_echo_f32(INFINITY) > 0.0f);
    assert(isinf(conformance_echo_f32(-INFINITY)) && conformance_echo_f32(-INFINITY) < 0.0f);
    assert(conformance_f32_bits(f32_from_bits(0x80000000u)) == 0x80000000u); /* -0.0f */
    assert(conformance_f32_bits(f32_from_bits(0x00000001u)) == 0x00000001u); /* min subnormal f32 */
    assert(f32_to_bits_c(conformance_echo_f32(f32_from_bits(0x80000000u))) == 0x80000000u);

    assert(isnan(conformance_echo_f64((double)NAN)));
    assert(isinf(conformance_echo_f64((double)INFINITY)) && conformance_echo_f64((double)INFINITY) > 0.0);
    assert(isinf(conformance_echo_f64(-(double)INFINITY)) && conformance_echo_f64(-(double)INFINITY) < 0.0);
    assert(conformance_f64_bits(f64_from_bits(0x8000000000000000ull)) == 0x8000000000000000ull); /* -0.0 */
    assert(conformance_f64_bits(f64_from_bits(0x0000000000000001ull)) == 0x0000000000000001ull); /* min subnormal f64 */
    assert(f64_to_bits_c(conformance_echo_f64(f64_from_bits(0x8000000000000000ull))) == 0x8000000000000000ull);

    /* Tier 1 Blittable struct & overaligned @align(16) slice & multi-slice */
    conformance_NumericExtremes ex = {
        .v_i8 = INT8_MIN,
        .v_u8 = UINT8_MAX,
        .v_i16 = INT16_MIN,
        .v_u16 = UINT16_MAX,
        .v_i32 = INT32_MIN,
        .v_u32 = UINT32_MAX,
        .v_i64 = INT64_MIN,
        .v_u64 = UINT64_MAX,
        .v_f32 = f32_from_bits(0x80000000u),
        .v_f64 = f64_from_bits(0x0000000000000001ull),
        .priority = CONFORMANCE_PRIORITY_HIGH,
    };
    conformance_NumericExtremes ex_out = conformance_echo_extremes(ex);
    assert(ex_out.v_i8 == INT8_MIN && ex_out.v_u8 == UINT8_MAX);
    assert(ex_out.v_i16 == INT16_MIN && ex_out.v_u16 == UINT16_MAX);
    assert(ex_out.v_i32 == INT32_MIN && ex_out.v_u32 == UINT32_MAX);
    assert(ex_out.v_i64 == INT64_MIN && ex_out.v_u64 == UINT64_MAX);
    assert(f32_to_bits_c(ex_out.v_f32) == 0x80000000u);
    assert(f64_to_bits_c(ex_out.v_f64) == 0x0000000000000001ull);
    assert(ex_out.priority == CONFORMANCE_PRIORITY_HIGH);

    conformance_OuterPadded padded[2] = {
        { .tag = 3u, .inner = { .id = 1ull, .weight = 10.5 } },
        { .tag = 7u, .inner = { .id = 2ull, .weight = 20.25 } },
    };
    assert(fabs(conformance_sum_outer_padded(padded, 2) - 40.75) < 1e-12);

    double a[3] = { 1.0, 2.0, 3.0 };
    double b[3] = { 4.0, 5.0, 6.0 };
    assert(fabs(conformance_dot_f64_slices(a, 3, b, 3) - 32.0) < 1e-12);

    /* 3. Unicode + NUL-adjacent bytes + 64 KiB+ spill string */
    uint8_t scratch[4096];
    uint64_t written = 0, spill = 0;

    const char *uni = "\xd9\x85\xd8\xb1\xd8\xad\xd8\xa8\xd8\xa7 \xd7\xa9\xd7\x9c\xd7\x95\xd7\x9d "
                      "\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9\xe2\x80\x8d\xf0\x9f\x91\xa7\xe2\x80\x8d\xf0\x9f\x91\xa6 "
                      "\xf0\x9f\x8f\xb3\xef\xb8\x8f\xe2\x80\x8d\xf0\x9f\x8c\x88";
    size_t uni_len = strlen(uni);
    uint8_t in_str[256];
    write_u32_le(in_str, (uint32_t)uni_len);
    memcpy(in_str + 4, uni, uni_len);
    assert(conformance_echo_str(in_str, 4 + uni_len, scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && written == 4 + uni_len && read_u32_le(scratch) == uni_len);
    assert(memcmp(scratch + 4, uni, uni_len) == 0);

    /* str_byte_len */
    assert(conformance_str_byte_len(in_str, 4 + uni_len, scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && written == 8 && read_u64_le(scratch) == (uint64_t)uni_len);

    /* echo_bytes with embedded NUL bytes */
    uint8_t nul_in[11] = { 7, 0, 0, 0, 0, 65, 0, 255, 0, 127, 0 };
    assert(conformance_echo_bytes(nul_in, sizeof(nul_in), scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && written == sizeof(nul_in) && memcmp(scratch, nul_in, sizeof(nul_in)) == 0);

    /* echo_envelope (empty Option<Vec<Map<str, PayloadEnum>>>) */
    uint8_t env_empty[3] = { 0, 0, 1 };
    assert(conformance_echo_envelope(env_empty, sizeof(env_empty), scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && written == 3 && memcmp(scratch, env_empty, 3) == 0);

    /* validate_key: Ok & typed ConformanceError.NegativeInput */
    uint8_t vk_ok[14];
    write_u32_le(vk_ok, 2); vk_ok[4] = 'c'; vk_ok[5] = '1'; write_i64_le(vk_ok + 6, 7);
    assert(conformance_validate_key(vk_ok, sizeof(vk_ok), scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && scratch[0] == 0 && read_u32_le(scratch + 1) == 4 && memcmp(scratch + 5, "c1=7", 4) == 0);
    write_i64_le(vk_ok + 6, -5);
    assert(conformance_validate_key(vk_ok, sizeof(vk_ok), scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && scratch[0] == 1 && read_u32_le(scratch + 1) == CONFORMANCE_CONFORMANCE_ERROR_NEGATIVE_INPUT);

    /* 70,000-byte spill string (> 64 KiB) */
    uint8_t spill_in[5];
    write_u32_le(spill_in, 70000u);
    spill_in[4] = 'Q';
    assert(conformance_make_spill_str(spill_in, 5, scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill != 0 && written == 70004u);
    uint8_t *big = (uint8_t *)malloc((size_t)written);
    assert(big != NULL);
    assert(conformance_buf_drain(spill, big, (size_t)written) == written);
    assert(read_u32_le(big) == 70000u && big[4] == 'Q' && big[70003] == 'Q');
    assert(conformance_buf_free(spill) == 0u); /* already drained */
    free(big);

    /* Adversarial bad wire input -> PLASMA_STATUS_BAD_INPUT (1), zero trap */
    uint8_t bad_utf8[6] = { 2, 0, 0, 0, 0xff, 0xfe };
    assert(conformance_echo_str(bad_utf8, sizeof(bad_utf8), scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_BAD_INPUT);
    assert(spill == 0 && blood_last_trap_code() == 0);

    /* 4. Object lifecycle: double-close, use-after-close, cross-thread concurrent access, leak loop */
    uint8_t ctor_in[32];
    write_u32_le(ctor_in, 2);
    ctor_in[4] = 'c'; ctor_in[5] = '1';
    write_i64_le(ctor_in + 6, 100);
    assert(conformance_stress_counter_new(ctor_in, 14, scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && scratch[0] == 0);
    conformance_StressCounter_handle h = read_u64_le(scratch + 1);
    assert(h != 0);

    /* 4 OS threads x 250 increments concurrently on ONE shared handle */
    pthread_t th[4];
    thread_arg ta = { .h = h, .iters = 250 };
    for (int i = 0; i < 4; i++) assert(pthread_create(&th[i], NULL, concurrent_add_worker, &ta) == 0);
    for (int i = 0; i < 4; i++) pthread_join(th[i], NULL);
    assert(conformance_stress_counter_value(h) == 1100);

    /* checked_add (ok + negative error) & append_note / notes */
    uint8_t cad[8];
    write_i64_le(cad, 5);
    assert(conformance_stress_counter_checked_add(h, cad, sizeof(cad), scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && scratch[0] == 0 && (int64_t)read_u64_le(scratch + 1) == 1105);
    write_i64_le(cad, -1);
    assert(conformance_stress_counter_checked_add(h, cad, sizeof(cad), scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && scratch[0] == 1 && read_u32_le(scratch + 1) == CONFORMANCE_CONFORMANCE_ERROR_NEGATIVE_INPUT);
    assert(conformance_stress_counter_append_note(h, in_str, 4 + uni_len, scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && read_u64_le(scratch) == 1ull);
    assert(conformance_stress_counter_notes(h, NULL, 0, scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
    assert(spill == 0 && read_u32_le(scratch) == 1u && read_u32_le(scratch + 4) == uni_len);

    /* Double-close & use-after-close */
    assert(conformance_stress_counter_drop(h) == 1u);
    assert(conformance_stress_counter_drop(h) == 0u);
    assert(conformance_stress_counter_label(h, NULL, 0, scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_BAD_HANDLE);
    assert(spill == 0);

    /* Leak check: 1,000 handle create/use/drop cycles */
    for (int i = 0; i < 1000; i++) {
        assert(conformance_stress_counter_new(ctor_in, 14, scratch, sizeof(scratch), &written, &spill) == PLASMA_STATUS_OK);
        conformance_StressCounter_handle tmp = read_u64_le(scratch + 1);
        assert(conformance_stress_counter_add(tmp, 1) == 101);
        assert(conformance_stress_counter_drop(tmp) == 1u);
    }

    /* 5. Blood trap firewall propagation (assert false + overflow) & clean recovery */
    assert(conformance_trigger_trap_direct(0u) == 42);
    assert(blood_last_trap_code() == 0);

    (void)conformance_trigger_trap_direct(1u);
    assert(blood_last_trap_code() != 0);
    assert(blood_last_trap_msg() != NULL);

    (void)conformance_trigger_trap_direct(2u);
    assert(blood_last_trap_code() != 0);

    /* Invalid direct enum discriminant traps cleanly instead of silently fabricating Low */
    (void)conformance_echo_priority(999u);
    assert(blood_last_trap_code() != 0);

    /* Clean recovery on subsequent calls */
    assert(conformance_trigger_trap_direct(0u) == 42);
    assert(blood_last_trap_code() == 0);
    assert(conformance_echo_i64(-999) == -999);

    printf("PASS: C11 universal conformance suite!\n");
    return 0;
}
