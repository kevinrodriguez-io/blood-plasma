#include <bit>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <iostream>
#include <limits>
#include <string>
#include <thread>
#include <vector>
#include "conformance.hpp"

int main() {
    /* 1. ABI verification */
    conformance::verify_abi();

    /* 2. All numeric extremes (Direct & IEEE-754 specials) */
    assert(conformance::echo_bool(true) == true);
    assert(conformance::echo_bool(false) == false);
    assert(conformance::echo_i8(std::numeric_limits<int8_t>::min()) == std::numeric_limits<int8_t>::min());
    assert(conformance::echo_i8(std::numeric_limits<int8_t>::max()) == std::numeric_limits<int8_t>::max());
    assert(conformance::echo_u8(std::numeric_limits<uint8_t>::max()) == std::numeric_limits<uint8_t>::max());
    assert(conformance::echo_i16(std::numeric_limits<int16_t>::min()) == std::numeric_limits<int16_t>::min());
    assert(conformance::echo_u16(std::numeric_limits<uint16_t>::max()) == std::numeric_limits<uint16_t>::max());
    assert(conformance::echo_i32(std::numeric_limits<int32_t>::min()) == std::numeric_limits<int32_t>::min());
    assert(conformance::echo_u32(std::numeric_limits<uint32_t>::max()) == std::numeric_limits<uint32_t>::max());
    assert(conformance::echo_i64(std::numeric_limits<int64_t>::min()) == std::numeric_limits<int64_t>::min());
    assert(conformance::echo_u64(std::numeric_limits<uint64_t>::max()) == std::numeric_limits<uint64_t>::max());
    assert(conformance::echo_priority(conformance::Priority::Critical) == conformance::Priority::Critical);

    assert(std::isnan(conformance::echo_f32(std::numeric_limits<float>::quiet_NaN())));
    assert(std::isinf(conformance::echo_f32(std::numeric_limits<float>::infinity())));
    assert(std::isinf(conformance::echo_f32(-std::numeric_limits<float>::infinity())));
    float neg0_f32 = std::bit_cast<float>(0x80000000u);
    float sub_f32 = std::bit_cast<float>(0x00000001u);
    assert(conformance::f32_bits(neg0_f32) == 0x80000000u);
    assert(conformance::f32_bits(sub_f32) == 0x00000001u);
    assert(std::bit_cast<uint32_t>(conformance::echo_f32(neg0_f32)) == 0x80000000u);

    assert(std::isnan(conformance::echo_f64(std::numeric_limits<double>::quiet_NaN())));
    assert(std::isinf(conformance::echo_f64(std::numeric_limits<double>::infinity())));
    assert(std::isinf(conformance::echo_f64(-std::numeric_limits<double>::infinity())));
    double neg0_f64 = std::bit_cast<double>(0x8000000000000000ull);
    double sub_f64 = std::bit_cast<double>(0x0000000000000001ull);
    assert(conformance::f64_bits(neg0_f64) == 0x8000000000000000ull);
    assert(conformance::f64_bits(sub_f64) == 0x0000000000000001ull);

    /* Tier 1 Blittable POD & @align(16) nested slice & multi-slice */
    conformance::NumericExtremes ex{};
    ex.v_i8 = INT8_MIN;
    ex.v_u8 = UINT8_MAX;
    ex.v_i16 = INT16_MIN;
    ex.v_u16 = UINT16_MAX;
    ex.v_i32 = INT32_MIN;
    ex.v_u32 = UINT32_MAX;
    ex.v_i64 = INT64_MIN;
    ex.v_u64 = UINT64_MAX;
    ex.v_f32 = neg0_f32;
    ex.v_f64 = sub_f64;
    ex.priority = static_cast<uint32_t>(conformance::Priority::High);
    auto ex2 = conformance::echo_extremes(ex);
    assert(ex2.v_i64 == INT64_MIN && ex2.v_u64 == UINT64_MAX);
    assert(std::bit_cast<uint32_t>(ex2.v_f32) == 0x80000000u);
    assert(std::bit_cast<uint64_t>(ex2.v_f64) == 0x0000000000000001ull);

    std::vector<conformance::OuterPadded> padded = {
        { 3u, { 1ull, 10.5 } },
        { 7u, { 2ull, 20.25 } },
    };
    assert(std::abs(conformance::sum_outer_padded(padded) - 40.75) < 1e-12);
    std::vector<double> da = { 1.0, 2.0, 3.0 }, db = { 4.0, 5.0, 6.0 };
    assert(std::abs(conformance::dot_f64_slices(da, db) - 32.0) < 1e-12);

    /* 3. Unicode stress + NUL-bearing bytes + 70 KiB spill */
    assert(conformance::echo_str("").empty());
    std::string uni = "مرحبا שלום 👨‍👩‍👧‍👦 👩🏽‍🔬 🏳️‍🌈 e\xcc\x81 日本語";
    assert(conformance::echo_str(uni) == uni);
    assert(conformance::str_byte_len(uni) == uni.size());

    std::vector<uint8_t> nul_bytes = { 0, 65, 0, 255, 0, 127, 0 };
    assert(conformance::echo_bytes(nul_bytes) == nul_bytes);

    std::string spill = conformance::make_spill_str(70000u, 'Z');
    assert(spill.size() == 70000 && spill.front() == 'Z' && spill.back() == 'Z');
    assert(conformance::echo_str(spill) == spill);

    /* 4. Deeply nested Option<Vec<Map<str, PayloadEnum>>> */
    conformance::NestedEnvelope empty_env{ std::nullopt, std::nullopt, false };
    auto empty_out = conformance::echo_envelope(empty_env);
    assert(!empty_out.data.has_value() && !empty_out.memo.has_value() && !empty_out.flag);

    std::map<std::string, conformance::PayloadEnum> m1;
    m1.emplace("empty", conformance::PayloadEnum_Empty{});
    m1.emplace("pair", conformance::PayloadEnum_IntPair{ INT64_MIN, UINT64_MAX });
    m1.emplace("flt", conformance::PayloadEnum_FloatSpecial{ std::numeric_limits<float>::quiet_NaN(), neg0_f64 });
    m1.emplace("blob", conformance::PayloadEnum_TextBlob{ uni, nul_bytes });
    m1.emplace("nested", conformance::PayloadEnum_Nested{
        conformance::InnerLeaf{ "leaf-" + uni, -3.5, nul_bytes },
        conformance::Priority::Critical,
    });
    conformance::NestedEnvelope env{ std::vector{ m1 }, std::optional<std::string>(uni), true };
    auto env_out = conformance::echo_envelope(env);
    assert(env_out.flag && env_out.memo == uni && env_out.data.has_value() && env_out.data->size() == 1);
    const auto &rm = (*env_out.data)[0];
    assert(std::holds_alternative<conformance::PayloadEnum_Empty>(rm.at("empty")));
    const auto &rp = std::get<conformance::PayloadEnum_IntPair>(rm.at("pair"));
    assert(rp.lo == INT64_MIN && rp.hi == UINT64_MAX);
    const auto &rf = std::get<conformance::PayloadEnum_FloatSpecial>(rm.at("flt"));
    assert(std::isnan(rf.f32v) && std::bit_cast<uint64_t>(rf.f64v) == 0x8000000000000000ull);
    const auto &rb = std::get<conformance::PayloadEnum_TextBlob>(rm.at("blob"));
    assert(rb.text == uni && rb.bytes == nul_bytes);
    const auto &rn = std::get<conformance::PayloadEnum_Nested>(rm.at("nested"));
    assert(rn.priority == conformance::Priority::Critical && rn.leaf.raw == nul_bytes);

    /* Typed errors */
    assert(conformance::validate_key("ok", 7) == "ok=7");
    bool caught_empty = false, caught_neg = false, caught_ovf = false;
    try { (void)conformance::validate_key("", 1); } catch (const conformance::ConformanceError &e) { caught_empty = (e.tag == conformance::ConformanceError::Tag::EmptyKey); }
    try { (void)conformance::validate_key("k", -9); } catch (const conformance::ConformanceError &e) { caught_neg = (e.tag == conformance::ConformanceError::Tag::NegativeInput && e.negative_input_value == -9); }
    try { (void)conformance::validate_key("k", 2000000); } catch (const conformance::ConformanceError &e) { caught_ovf = (e.tag == conformance::ConformanceError::Tag::Overflow); }
    assert(caught_empty && caught_neg && caught_ovf);

    /* 5. Object lifecycle: cross-thread handoff, 4-thread parallel handles, double-close, use-after-close, leak loop */
    auto ctr = conformance::StressCounter::create("cpp", 10);
    {
        std::thread t1([&ctr]() { for (int i = 0; i < 500; ++i) (void)ctr.add(1); });
        t1.join();
        std::thread t2([&ctr]() { for (int i = 0; i < 500; ++i) (void)ctr.add(1); });
        t2.join();
    }
    assert(ctr.value() == 1010);
    assert(ctr.label() == "cpp:1010");
    /* Concurrent same-handle mutation + reads: 4 OS threads x 250 add(1) on shared handle */
    {
        std::vector<std::thread> shared_threads;
        for (int t = 0; t < 4; ++t) {
            shared_threads.emplace_back([&ctr]() {
                for (int i = 0; i < 250; ++i) {
                    (void)ctr.add(1);
                    if ((i & 31) == 0) (void)ctr.value();
                }
            });
        }
        for (auto &th : shared_threads) th.join();
        assert(ctr.value() == 2010);
    }
    assert(ctr.append_note(uni) == 1);
    assert(ctr.notes().size() == 1 && ctr.notes()[0] == uni);

    /* 4 OS threads each creating, mutating, calling wire/direct FFI, and dropping their own handle in parallel */
    std::vector<std::thread> threads;
    for (int t = 0; t < 4; ++t) {
        threads.emplace_back([t, &uni]() {
            auto local = conformance::StressCounter::create("cpp-" + std::to_string(t), t * 100);
            for (int i = 0; i < 250; ++i) (void)local.add(1);
            assert(local.value() == t * 100 + 250);
            assert(local.label() == "cpp-" + std::to_string(t) + ":" + std::to_string(t * 100 + 250));
            assert(conformance::echo_str(uni) == uni);
            std::string sp = conformance::make_spill_str(5000u, static_cast<uint8_t>('A' + t));
            assert(sp.size() == 5000 && sp.front() == static_cast<char>('A' + t));
        });
    }
    for (auto &th : threads) th.join();

    ctr.reset();
    ctr.reset(); /* double-close safe */
    bool caught_uac = false;
    try { (void)ctr.label(); } catch (const std::runtime_error &) { caught_uac = true; }
    assert(caught_uac);

    for (int i = 0; i < 1000; ++i) {
        auto tmp = conformance::StressCounter::create("leak", i);
        assert(tmp.add(1) == i + 1);
    }

    /* 6. Trap propagation & recovery */
    assert(conformance::trigger_trap_wire(0u, "hi") == "ok:hi");
    bool caught_trap = false;
    try { (void)conformance::trigger_trap_wire(1u, "boom"); } catch (const std::runtime_error &e) {
        caught_trap = (std::string(e.what()).find("trap") != std::string::npos);
    }
    assert(caught_trap);
    assert(conformance::trigger_trap_wire(0u, "recovered") == "ok:recovered");

    std::cout << "PASS: C++23 universal conformance suite!\n";
    return 0;
}
