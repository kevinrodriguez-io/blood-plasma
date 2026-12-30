#include "rich.h"
#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static void expect_near(double got, double want) {
    assert(fabs(got - want) < 1e-6);
}

int main(void) {
    assert(rich_abi_hash() == RICH_PLASMA_ABI_HASH);
    assert(rich_wire_version() == RICH_PLASMA_WIRE_VERSION);

    /* Refinement compile-time/inline check helpers */
    assert(rich_Port_check(443));
    assert(rich_Port_check(65535));
    assert(!rich_Port_check(0));
    assert(rich_Ratio_check(0.0));
    assert(rich_Ratio_check(0.5));
    assert(rich_Ratio_check(1.0));
    assert(!rich_Ratio_check(-0.01));
    assert(!rich_Ratio_check(1.01));

    /* Raw wire refinement guard at FFI entry: port=0 must return STATUS_BAD_INPUT without trapping! */
    {
        uint8_t bad_in[2] = { 0, 0 };
        uint8_t scratch[64] = { 0 };
        uint64_t written = 0, spill = 0;
        uint32_t st = rich_echo_port(bad_in, sizeof(bad_in), scratch, sizeof(scratch), &written, &spill);
        assert(st == PLASMA_STATUS_BAD_INPUT);
        assert(spill == 0);
        assert(blood_last_trap_code() == 0);
    }
    /* Valid raw wire port=8080 -> 8080 */
    {
        uint16_t p = 8080u;
        uint8_t ok_in[2];
        memcpy(ok_in, &p, 2);
        uint8_t scratch[64] = { 0 };
        uint64_t written = 0, spill = 0;
        uint32_t st = rich_echo_port(ok_in, sizeof(ok_in), scratch, sizeof(scratch), &written, &spill);
        assert(st == PLASMA_STATUS_OK && spill == 0 && written == 2);
        uint16_t out_p = 0;
        memcpy(&out_p, scratch, 2);
        assert(out_p == 8080u);
    }

    /* Zero-copy OwnedSlice<f64> */
    {
        uint32_t n = 5u;
        uint8_t in_buf[4];
        memcpy(in_buf, &n, 4);
        uint8_t scratch[128] = { 0 };
        uint64_t written = 0, spill = 0;
        uint32_t st = rich_make_f64_ramp(in_buf, sizeof(in_buf), scratch, sizeof(scratch), &written, &spill);
        assert(st == PLASMA_STATUS_OK && spill == 0);
        rich_PlasmaOwnedSlice sl = { 0 };
        assert(rich_owned_slice_from_wire(scratch, (size_t)written, &sl));
        assert(sl.len == 5u && sl.cap >= 5u && sl.handle != 0u);
        const double *data = rich_slice_data_f64(&sl);
        assert(data != NULL);
        for (uint64_t i = 0; i < sl.len; ++i) {
            expect_near(data[i], (double)i * 1.5);
        }
        assert(rich_slice_drop_f64(sl.handle) == 1u);
    }

    /* Zero-copy OwnedSlice<u8> */
    {
        uint32_t n = 6u;
        uint8_t in_buf[4];
        memcpy(in_buf, &n, 4);
        uint8_t scratch[128] = { 0 };
        uint64_t written = 0, spill = 0;
        uint32_t st = rich_make_u8_pattern(in_buf, sizeof(in_buf), scratch, sizeof(scratch), &written, &spill);
        assert(st == PLASMA_STATUS_OK && spill == 0);
        rich_PlasmaOwnedSlice sl = { 0 };
        assert(rich_owned_slice_from_wire(scratch, (size_t)written, &sl));
        assert(sl.len == 6u && sl.handle != 0u);
        const uint8_t *data = rich_slice_data_u8(&sl);
        assert(data != NULL);
        for (uint64_t i = 0; i < sl.len; ++i) {
            assert(data[i] == (uint8_t)((i * 3u) % 251u));
        }
        assert(rich_slice_drop_u8(sl.handle) == 1u);
    }

    /* Zero-copy Particle.SoA return + direct zero-copy Particle.SoA.View round-trip */
    {
        uint32_t count = 4u;
        uint8_t in_buf[4];
        memcpy(in_buf, &count, 4);
        uint8_t scratch[128] = { 0 };
        uint64_t written = 0, spill = 0;
        uint32_t st = rich_make_particles(in_buf, sizeof(in_buf), scratch, sizeof(scratch), &written, &spill);
        assert(st == PLASMA_STATUS_OK && spill == 0);
        rich_Particle_SoAView soa = { 0 };
        assert(rich_particle_soa_from_wire(scratch, (size_t)written, &soa));
        assert(soa.len == 4u && soa.handle != 0u);
        const double *xs = rich_particle_soa_x(&soa);
        const double *ys = rich_particle_soa_y(&soa);
        const float *ms = rich_particle_soa_mass(&soa);
        assert(xs != NULL && ys != NULL && ms != NULL);
        /* i=0..3: x=1,3,5,7; y=0.5,-2.5,-5.5,-8.5; mass=1,2,3,4 -> sum(x*mass) = 1*1 + 3*2 + 5*3 + 7*4 = 50 */
        expect_near(xs[0], 1.0);
        expect_near(xs[3], 7.0);
        expect_near(ys[1], -2.5);
        expect_near((double)ms[3], 4.0);

        double wsum = rich_weighted_x_sum(xs, (size_t)soa.len, ys, (size_t)soa.len, ms, (size_t)soa.len);
        expect_near(wsum, 50.0);
        assert(rich_particle_soa_drop(soa.handle) == 1u);
    }

    printf("PASS: C11 Issue #6 live test (refinements, OwnedSlice, std.SoA zero-copy & SoA.View)!\n");
    return 0;
}
