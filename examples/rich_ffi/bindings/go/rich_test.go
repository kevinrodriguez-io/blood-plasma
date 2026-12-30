package rich

import (
	"errors"
	"math"
	"net/url"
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

	// 5. Zero-copy OwnedSlice[float64] & OwnedSlice[uint8]
	ramp, err := MakeF64Ramp(5)
	if err != nil {
		t.Fatal(err)
	}
	defer ramp.Close()
	if ramp.Len() != 5 {
		t.Fatalf("ramp len=%d", ramp.Len())
	}
	near(t, ramp.Slice()[4], 6.0)

	pat, err := MakeU8Pattern(6)
	if err != nil {
		t.Fatal(err)
	}
	defer pat.Close()
	if len(pat.Slice()) != 6 || pat.Slice()[5] != 15 {
		t.Fatalf("pat mismatch: %v", pat.Slice())
	}

	// 6. Zero-copy ParticleSoA + ParticleSoAView round-trip
	batch, err := MakeParticles(4)
	if err != nil {
		t.Fatal(err)
	}
	defer batch.Close()
	if batch.Len() != 4 {
		t.Fatalf("particles len=%d", batch.Len())
	}
	near(t, batch.X()[3], 7.0)
	near(t, batch.Y()[1], -2.5)
	near(t, float64(batch.Mass()[2]), 3.0)
	wsum := WeightedXSum(batch.View())
	near(t, wsum, 50.0)
}
