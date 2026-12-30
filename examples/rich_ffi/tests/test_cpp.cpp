#include "rich.hpp"
#include <cassert>
#include <chrono>
#include <cmath>
#include <iostream>
#include <stdexcept>

static void expect_near(double got, double want) {
    assert(std::fabs(got - want) < 1e-6);
}

int main() {
    rich::verify_abi();

    // 1. Refinement validation
    bool threw_port = false;
    try { (void)rich::Port(0); } catch (const std::invalid_argument&) { threw_port = true; }
    assert(threw_port);
    bool threw_ratio = false;
    try { (void)rich::Ratio(1.25); } catch (const std::invalid_argument&) { threw_ratio = true; }
    assert(threw_ratio);
    assert(rich::echo_port(rich::Port(8443)) == 8443u);
    // Verify refined types support C++20/23 operator<=> inside ordered containers (std::set / std::map)
    std::set<rich::Port> port_set = { rich::Port(8443), rich::Port(80), rich::Port(443), rich::Port(443) };
    assert(port_set.size() == 3 && port_set.begin()->value() == 80u);
    std::map<rich::Port, int> port_map = { { rich::Port(443), 1 }, { rich::Port(8080), 2 } };
    assert(port_map.at(rich::Port(443)) == 1 && port_map.at(rich::Port(8080)) == 2);

    // 2. EventRecord with ALL rich standard types + struct field defaults + default param (delta_ms=50)
    std::array<uint8_t, 16> uuid = {
        0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
        0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10
    };
    auto ts = std::chrono::system_clock::time_point(
        std::chrono::duration_cast<std::chrono::system_clock::duration>(
            std::chrono::nanoseconds(1700000000123000000LL)));
    rich::EventRecord ev{
        .id = uuid,
        .endpoint = "https://blood-lang.org/plasma?v=6",
        .latency = std::chrono::nanoseconds(120'000'000LL),
        .recorded_at = ts,
        .monotonic = 999'000ULL,
        .coord = { -42LL, "west-2" },
        .nested = { { "a", { 1LL, std::nullopt, 3LL } } },
    };
    // Verify defaults applied by struct member initializers!
    assert(ev.tags.empty());
    assert(ev.port.value() == 8080u);
    expect_near(ev.ratio.value(), 0.5);
    assert(ev.severity == rich::Severity::Info);
    assert(!ev.note.has_value());
    assert(ev.enabled == true);
    ev.tags.insert("soa");
    ev.tags.insert("zero-copy");

    // Call with default `delta_ms = 50` omitted!
    auto rt = rich::roundtrip_event(ev);
    assert(rt.id == uuid);
    assert(rt.endpoint == "https://blood-lang.org/plasma?v=6");
    assert(rt.latency == std::chrono::nanoseconds(170'000'000LL));
    assert(rt.monotonic == 999'001ULL);
    assert(std::get<0>(rt.coord) == -42LL && std::get<1>(rt.coord) == "west-2");
    assert(rt.nested.at("a").size() == 3 && rt.nested.at("a")[0] == 1LL && !rt.nested.at("a")[1].has_value() && rt.nested.at("a")[2] == 3LL);
    assert(rt.tags.count("soa") == 1 && rt.tags.count("zero-copy") == 1);
    assert(rt.port.value() == 8080u);

    // 3. Recursive Box<Expr> enum + default param `scale = 1`
    auto e10 = std::make_shared<rich::Expr>(rich::Expr_Lit{ 10 });
    auto e3 = std::make_shared<rich::Expr>(rich::Expr_Lit{ 3 });
    auto eneg = std::make_shared<rich::Expr>(rich::Expr_Neg{ e3 });
    rich::Expr tree{ rich::Expr_Add{ e10, eneg } };
    assert(rich::eval_expr(tree) == 7);
    assert(rich::eval_expr(tree, 4) == 28);
    auto neg_tree = rich::negate_expr(tree);
    assert(rich::eval_expr(neg_tree) == -7);

    // 4. Multi-error row `fails { ParseErr, IoErr }` + default refined param `port = Port(443)`
    assert(rich::parse_and_connect("api.example") == "connected:api.example:443");
    assert(rich::parse_and_connect("api.example", rich::Port(9000)) == "connected:api.example:9000");
    {
        bool caught = false;
        try { (void)rich::parse_and_connect(""); }
        catch (const rich::IoErrOrParseErr& err) {
            assert(err.tag == rich::IoErrOrParseErr::Tag::ParseErr);
            assert(err.parse_err_error.tag == rich::ParseErr::Tag::Empty);
            caught = true;
        }
        assert(caught);
    }
    {
        bool caught = false;
        try { (void)rich::parse_and_connect("bad_syntax"); }
        catch (const rich::IoErrOrParseErr& err) {
            assert(err.tag == rich::IoErrOrParseErr::Tag::ParseErr);
            assert(err.parse_err_error.tag == rich::ParseErr::Tag::Invalid);
            assert(err.parse_err_error.invalid_line == 7u);
            caught = true;
        }
        assert(caught);
    }
    {
        bool caught = false;
        try { (void)rich::parse_and_connect("bad_io"); }
        catch (const rich::IoErrOrParseErr& err) {
            assert(err.tag == rich::IoErrOrParseErr::Tag::IoErr);
            assert(err.io_err_error.tag == rich::IoErr::Tag::Invalid);
            assert(err.io_err_error.invalid_detail == "peer reset");
            caught = true;
        }
        assert(caught);
    }
    {
        bool caught = false;
        try { (void)rich::parse_and_connect("closed"); }
        catch (const rich::IoErrOrParseErr& err) {
            assert(err.tag == rich::IoErrOrParseErr::Tag::IoErr);
            assert(err.io_err_error.tag == rich::IoErr::Tag::Closed);
            caught = true;
        }
        assert(caught);
    }

    // 5. Zero-copy OwnedSlice<double> & OwnedSlice<uint8_t> with defaults
    {
        auto ramp = rich::make_f64_ramp(); // default n = 4
        assert(ramp.size() == 4);
        auto sp = ramp.span();
        expect_near(sp[0], 0.0);
        expect_near(sp[3], 4.5);

        auto pat = rich::make_u8_pattern(); // default n = 8
        assert(pat.size() == 8 && pat.span()[5] == 15u);
    }

    // 6. Zero-copy Particle.SoA RAII + Particle.SoA.View round-trip
    {
        auto batch = rich::make_particles(); // default count = 4
        assert(batch.size() == 4);
        expect_near(batch.x()[2], 5.0);
        expect_near(batch.y()[2], -5.5);
        expect_near(batch.mass()[2], 3.0);
        expect_near(rich::weighted_x_sum(batch.view()), 50.0);

        // Empty OwnedSlice & SoA
        auto empty_ramp = rich::make_f64_ramp(0);
        assert(empty_ramp.empty() && empty_ramp.span().empty());
        auto empty_parts = rich::make_particles(0);
        assert(empty_parts.empty() && empty_parts.x().empty());

        // Mismatched SoAView column lengths must throw std::invalid_argument
        bool threw_mismatch = false;
        try {
            double bad_x[2] = { 1.0, 2.0 };
            double bad_y[1] = { 1.0 };
            float bad_m[2] = { 1.0f, 1.0f };
            (void)rich::weighted_x_sum(rich::ParticleSoAView{ bad_x, bad_y, bad_m });
        } catch (const std::invalid_argument&) {
            threw_mismatch = true;
        }
        assert(threw_mismatch);
    }

    // 7. Non-scalar OwnedSlice<Vec2>, Entity.SoA (nested Vec2 + Severity), and multi-param blittable Vec2 + slice
    {
        auto vecs = rich::make_vec2_slice();
        assert(vecs.size() == 3);
        expect_near(vecs.span()[2].x, 3.0);
        expect_near(vecs.span()[2].y, -4.0);

        auto ents = rich::make_entities();
        assert(ents.size() == 3);
        expect_near(ents.pos()[1].x, 11.0);
        assert(ents.severity()[0] == rich::Severity::Info && ents.severity()[2] == rich::Severity::Fatal);
        assert(ents.id()[2] == 102u);
        expect_near(rich::sum_active_entity_x(ents.view()), 12.0);

        double xs[2] = { 10.0, 20.0 };
        expect_near(rich::scale_vec2_and_sum(rich::Vec2{ 3.0, 4.0 }, xs), 37.0);
    }

    // 8. Hostile wire depth > 64 rejected by C++ WireReader::DepthGuard
    {
        std::vector<uint8_t> deep;
        for (int i = 0; i < 70; ++i) {
            uint32_t neg_tag = 1u;
            uint8_t b[4];
            std::memcpy(b, &neg_tag, 4);
            deep.insert(deep.end(), b, b + 4);
        }
        uint32_t lit_tag = 0u;
        int64_t lit_val = 42;
        uint8_t b4[4], b8[8];
        std::memcpy(b4, &lit_tag, 4);
        std::memcpy(b8, &lit_val, 8);
        deep.insert(deep.end(), b4, b4 + 4);
        deep.insert(deep.end(), b8, b8 + 8);
        rich::detail::WireReader r{ deep.data(), deep.size(), 0 };
        bool threw_depth = false;
        try { (void)rich::detail::decode_expr(r); } catch (const std::runtime_error&) { threw_depth = true; }
        assert(threw_depth);
    }

    std::cout << "PASS: C++23 Issue #6 live test (all rich types, Box<Expr>, multi-fails, refinements, defaults, non-scalar SoA & depth guard)!\n";
    return 0;
}
