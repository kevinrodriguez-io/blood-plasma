package rich

import (
	"encoding/binary"
	"errors"
	"math"
	"net/url"
	"sync"
	"testing"
	"time"
)

func near(t *testing.T, got, want float64) {
	t.Helper()
	if math.Abs(got-want) > 1e-6 {
		t.Fatalf("expected %v, got %v", want, got)
	}
}

func TestRichIssue6Live(t *testing.T) {
	if err := VerifyABI(); err != nil {
		t.Fatalf("VerifyABI failed: %v", err)
	}

	// 1. Refinement checks
	if _, err := NewPort(0); err == nil {
		t.Fatal("NewPort(0) must fail")
	}
	if _, err := NewRatio(1.2); err == nil {
		t.Fatal("NewRatio(1.2) must fail")
	}
	p8443, err := NewPort(8443)
	if err != nil {
		t.Fatal(err)
	}
	gotPort, err := EchoPort(p8443)
	if err != nil || gotPort != 8443 {
		t.Fatalf("EchoPort: got (%d, %v)", gotPort, err)
	}

	// 2. EventRecord with ALL rich stdlib types
	uid := [16]byte{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16}
	u, err := url.Parse("https://blood-lang.org/go")
	if err != nil {
		t.Fatal(err)
	}
	ts := time.Unix(1700000000, 123456789).UTC()
	v1 := int64(10)
	v3 := int64(-3)
	note := "go-note"
	p8080, _ := NewPort(8080)
	r05, _ := NewRatio(0.5)
	ev := EventRecord{
		Id:         uid,
		Endpoint:   u,
		Latency:    120 * time.Millisecond,
		RecordedAt: ts,
		Monotonic:  12345,
		Coord:      PlasmaTuple2[int64, string]{F0: -88, F1: "us-central"},
		Nested:     map[string][]*int64{"k": {&v1, nil, &v3}},
		Tags:       map[string]struct{}{"go": {}, "soa": {}},
		Port:       p8080,
		Ratio:      r05,
		Severity:   SeverityWarn,
		Note:       &note,
		Enabled:    true,
	}
	rt, err := RoundtripEvent(ev, 50)
	if err != nil {
		t.Fatalf("RoundtripEvent failed: %v", err)
	}
	if rt.Id != uid || rt.Endpoint.String() != "https://blood-lang.org/go" {
		t.Fatalf("id/url mismatch: %+v", rt)
	}
	if rt.Latency != 170*time.Millisecond || !rt.RecordedAt.Equal(ts) || rt.Monotonic != 12346 {
		t.Fatalf("time/monotonic mismatch: %+v", rt)
	}
	if rt.Coord.F0 != -88 || rt.Coord.F1 != "us-central" {
		t.Fatalf("tuple mismatch: %+v", rt.Coord)
	}
	if len(rt.Nested["k"]) != 3 || *rt.Nested["k"][0] != 10 || rt.Nested["k"][1] != nil || *rt.Nested["k"][2] != -3 {
		t.Fatalf("nested mismatch: %+v", rt.Nested)
	}
	if _, ok := rt.Tags["soa"]; !ok || len(rt.Tags) != 2 {
		t.Fatalf("tags mismatch: %+v", rt.Tags)
	}
	if rt.Port.Value() != 8080 || rt.Note == nil || *rt.Note != "go-note" {
		t.Fatalf("port/note mismatch: %+v", rt)
	}

	// 3. Recursive Box<Expr>
	e10 := Expr{Tag: 0, LitV0: 10}
	e3 := Expr{Tag: 0, LitV0: 3}
	eneg := Expr{Tag: 1, NegInner: &e3}
	tree := Expr{Tag: 2, AddLeft: &e10, AddRight: &eneg}
	val, err := EvalExpr(tree, 3)
	if err != nil || val != 21 {
		t.Fatalf("EvalExpr: got (%d, %v)", val, err)
	}
	nt, err := NegateExpr(tree)
	if err != nil {
		t.Fatal(err)
	}
	nval, err := EvalExpr(nt, 1)
	if err != nil || nval != -7 {
		t.Fatalf("NegateExpr eval: got (%d, %v)", nval, err)
	}

	// 4. Multi-error union
	p443, _ := NewPort(443)
	okStr, err := ParseAndConnect("gohost", p443)
	if err != nil || okStr != "connected:gohost:443" {
		t.Fatalf("ParseAndConnect ok: (%q, %v)", okStr, err)
	}
	for _, tc := range []struct {
		in   string
		kind string
	}{
		{"", "ParseErr"},
		{"bad_syntax", "ParseErr"},
		{"bad_io", "IoErr"},
		{"closed", "IoErr"},
	} {
		_, err := ParseAndConnect(tc.in, p443)
		var uerr *IoErrOrParseErr
		if !errors.As(err, &uerr) || uerr.Kind != tc.kind {
			t.Fatalf("ParseAndConnect(%q): expected %s, got %v", tc.in, tc.kind, err)
		}
	}

	// 5. Zero-copy OwnedSlice[float64] & OwnedSlice[uint8] via race-free WithSlice / Copy
	ramp, err := MakeF64Ramp(5)
	if err != nil {
		t.Fatal(err)
	}
	defer ramp.Close()
	if ramp.Len() != 5 {
		t.Fatalf("ramp len=%d", ramp.Len())
	}
	ramp.WithSlice(func(xs []float64) { near(t, xs[4], 6.0) })

	pat, err := MakeU8Pattern(6)
	if err != nil {
		t.Fatal(err)
	}
	defer pat.Close()
	patCopy := pat.Copy()
	if len(patCopy) != 6 || patCopy[5] != 15 {
		t.Fatalf("pat mismatch: %v", patCopy)
	}

	// 6. Zero-copy ParticleSoA + ParticleSoAView round-trip via WithView / CopyView
	batch, err := MakeParticles(4)
	if err != nil {
		t.Fatal(err)
	}
	defer batch.Close()
	if batch.Len() != 4 {
		t.Fatalf("particles len=%d", batch.Len())
	}
	copiedView := batch.CopyView()
	near(t, copiedView.X[3], 7.0)
	near(t, copiedView.Y[1], -2.5)
	near(t, float64(copiedView.Mass[2]), 3.0)
	batch.WithView(func(v ParticleSoAView) {
		near(t, WeightedXSum(v), 50.0)
	})

	// 7. Empty OwnedSlice & SoA + mismatched SoAView length panic check
	emptyRamp, err := MakeF64Ramp(0)
	if err != nil || emptyRamp.Len() != 0 {
		t.Fatalf("emptyRamp: (%v, %v)", emptyRamp, err)
	}
	_ = emptyRamp.Close()
	emptyParts, err := MakeParticles(0)
	if err != nil || emptyParts.Len() != 0 {
		t.Fatalf("emptyParts: (%v, %v)", emptyParts, err)
	}
	_ = emptyParts.Close()

	func() {
		defer func() {
			if recover() == nil {
				t.Fatal("expected panic on mismatched ParticleSoAView column lengths")
			}
		}()
		_ = WeightedXSum(ParticleSoAView{X: []float64{1, 2}, Y: []float64{1}, Mass: []float32{1, 1}})
	}()

	// 8. Non-scalar OwnedSlice[Vec2], EntitySoA (Vec2 + Severity), and multi-param blittable
	vecs, err := MakeVec2Slice(3)
	if err != nil {
		t.Fatal(err)
	}
	defer vecs.Close()
	vecs.WithSlice(func(xs []Vec2) {
		if len(xs) != 3 {
			t.Fatalf("vecs len=%d", len(xs))
		}
		near(t, xs[2].X, 3.0)
		near(t, xs[2].Y, -4.0)
	})

	ents, err := MakeEntities(3)
	if err != nil {
		t.Fatal(err)
	}
	defer ents.Close()
	ents.WithView(func(ev EntitySoAView) {
		if len(ev.Pos) != 3 || ev.Severity[0] != SeverityInfo || ev.Severity[2] != SeverityFatal || ev.Id[2] != 102 {
			t.Fatalf("entities mismatch: len=%d sev=%v id=%v", len(ev.Pos), ev.Severity, ev.Id)
		}
		near(t, SumActiveEntityX(ev), 12.0)
	})
	near(t, ScaleVec2AndSum(Vec2{X: 3.0, Y: 4.0}, []float64{10.0, 20.0}), 37.0)

	// 9. Concurrent Close() vs WithSlice / WithView under go test -race!
	for iter := 0; iter < 16; iter++ {
		r2, err := MakeF64Ramp(8)
		if err != nil {
			t.Fatal(err)
		}
		p2, err := MakeParticles(8)
		if err != nil {
			t.Fatal(err)
		}
		var wg sync.WaitGroup
		wg.Add(4)
		go func() {
			defer wg.Done()
			r2.WithSlice(func(xs []float64) {
				if len(xs) == 8 {
					_ = xs[7]
				}
			})
		}()
		go func() {
			defer wg.Done()
			_ = r2.Close()
		}()
		go func() {
			defer wg.Done()
			p2.WithView(func(v ParticleSoAView) {
				if len(v.X) == 8 {
					_ = v.X[7]
				}
			})
		}()
		go func() {
			defer wg.Done()
			_ = p2.Close()
		}()
		wg.Wait()
	}

	// 10. Hostile wire depth > 64, dec_port refinement guard, writeTimestamp exact boundary, and hostile 0xFFFFFFFF length!
	var deep []byte
	for i := 0; i < 70; i++ {
		deep = binary.LittleEndian.AppendUint32(deep, 1)
	}
	deep = binary.LittleEndian.AppendUint32(deep, 0)
	deep = binary.LittleEndian.AppendUint64(deep, 42)
	rr := &wireReader{data: deep}
	_ = dec_expr(rr)
	if rr.err == nil {
		t.Fatal("expected max wire depth error from Go wireReader")
	}
	badPortR := &wireReader{data: []byte{0, 0}}
	_ = dec_port(badPortR)
	if badPortR.err == nil {
		t.Fatal("expected dec_port to reject port=0")
	}

	// Exact int64 nanosecond boundaries for writeTimestamp
	wMax := &wireWriter{}
	wMax.writeTimestamp(time.Unix(9223372036, 854775807))
	if wMax.err != nil {
		t.Fatalf("expected MaxInt64 timestamp to succeed, got %v", wMax.err)
	}
	wOver := &wireWriter{}
	wOver.writeTimestamp(time.Unix(9223372036, 854775808))
	if wOver.err == nil {
		t.Fatal("expected MaxInt64+1ns timestamp to fail with overflow error")
	}
	wMin := &wireWriter{}
	wMin.writeTimestamp(time.Unix(-9223372037, 145224192))
	if wMin.err != nil {
		t.Fatalf("expected MinInt64 timestamp to succeed, got %v", wMin.err)
	}
	wUnder := &wireWriter{}
	wUnder.writeTimestamp(time.Unix(-9223372037, 145224191))
	if wUnder.err == nil {
		t.Fatal("expected MinInt64-1ns timestamp to fail with overflow error")
	}

	// Hostile 0xFFFFFFFF container length must fail cleanly without OOM!
	var hostile []byte
	hostile = append(hostile, make([]byte, 16)...)         // uuid
	hostile = binary.LittleEndian.AppendUint32(hostile, 0) // url len 0
	hostile = append(hostile, make([]byte, 24)...)         // latency + recorded_at + monotonic
	hostile = append(hostile, make([]byte, 8)...)          // coord.0
	hostile = binary.LittleEndian.AppendUint32(hostile, 0) // coord.1 len 0
	hostile = binary.LittleEndian.AppendUint32(hostile, 0xFFFFFFFF) // hostile nested map len!
	hr := &wireReader{data: hostile}
	_ = dec_event_record(hr)
	if hr.err == nil {
		t.Fatal("expected hostile 0xFFFFFFFF map length to fail with truncated error")
	}
}
