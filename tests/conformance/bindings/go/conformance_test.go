package conformance

import (
	"bytes"
	"errors"
	"fmt"
	"math"
	"strings"
	"sync"
	"testing"
)

func TestConformanceUniversal(t *testing.T) {
	// 1. ABI verification + mismatch rejection
	if err := VerifyABI(); err != nil {
		t.Fatalf("VerifyABI failed: %v", err)
	}
	if PlasmaABIHash == 0 || (PlasmaABIHash^1) == PlasmaABIHash {
		t.Fatalf("invalid PlasmaABIHash")
	}

	// 2. All numeric extremes & IEEE-754 specials
	if !EchoBool(true) || EchoBool(false) {
		t.Fatalf("EchoBool failed")
	}
	if EchoI8(math.MinInt8) != math.MinInt8 || EchoI8(math.MaxInt8) != math.MaxInt8 {
		t.Fatalf("EchoI8 extremes failed")
	}
	if EchoU8(math.MaxUint8) != math.MaxUint8 {
		t.Fatalf("EchoU8 max failed")
	}
	if EchoI16(math.MinInt16) != math.MinInt16 || EchoU16(math.MaxUint16) != math.MaxUint16 {
		t.Fatalf("EchoI16/U16 extremes failed")
	}
	if EchoI32(math.MinInt32) != math.MinInt32 || EchoU32(math.MaxUint32) != math.MaxUint32 {
		t.Fatalf("EchoI32/U32 extremes failed")
	}
	if EchoI64(math.MinInt64) != math.MinInt64 || EchoI64(math.MaxInt64) != math.MaxInt64 {
		t.Fatalf("EchoI64 extremes failed")
	}
	if EchoU64(math.MaxUint64) != math.MaxUint64 {
		t.Fatalf("EchoU64 max failed")
	}
	if EchoPriority(PriorityCritical) != PriorityCritical {
		t.Fatalf("EchoPriority failed")
	}

	if !math.IsNaN(float64(EchoF32(float32(math.NaN())))) {
		t.Fatalf("EchoF32 NaN failed")
	}
	if !math.IsInf(float64(EchoF32(float32(math.Inf(1)))), 1) || !math.IsInf(float64(EchoF32(float32(math.Inf(-1)))), -1) {
		t.Fatalf("EchoF32 Inf failed")
	}
	neg0F32 := math.Float32frombits(0x80000000)
	subF32 := math.Float32frombits(1)
	if F32Bits(neg0F32) != 0x80000000 || F32Bits(subF32) != 1 || math.Float32bits(EchoF32(neg0F32)) != 0x80000000 {
		t.Fatalf("F32 special bits failed")
	}

	if !math.IsNaN(EchoF64(math.NaN())) || !math.IsInf(EchoF64(math.Inf(1)), 1) || !math.IsInf(EchoF64(math.Inf(-1)), -1) {
		t.Fatalf("EchoF64 specials failed")
	}
	neg0F64 := math.Float64frombits(0x8000000000000000)
	subF64 := math.Float64frombits(1)
	if F64Bits(neg0F64) != 0x8000000000000000 || F64Bits(subF64) != 1 {
		t.Fatalf("F64 special bits failed")
	}

	// Tier 1 Blittable POD + nested @align(16) slice + multi-slice
	ex := NumericExtremes{
		VI8:      math.MinInt8,
		VU8:      math.MaxUint8,
		VI16:     math.MinInt16,
		VU16:     math.MaxUint16,
		VI32:     math.MinInt32,
		VU32:     math.MaxUint32,
		VI64:     math.MinInt64,
		VU64:     math.MaxUint64,
		VF32:     neg0F32,
		VF64:     subF64,
		Priority: PriorityHigh,
	}
	ex2 := EchoExtremes(ex)
	if ex2.VI64 != math.MinInt64 || ex2.VU64 != math.MaxUint64 || math.Float32bits(ex2.VF32) != 0x80000000 || math.Float64bits(ex2.VF64) != 1 || ex2.Priority != PriorityHigh {
		t.Fatalf("EchoExtremes mismatch: %+v", ex2)
	}

	padded := []OuterPadded{
		{Tag: 3, Inner: Aligned16{Id: 1, Weight: 10.5}},
		{Tag: 7, Inner: Aligned16{Id: 2, Weight: 20.25}},
	}
	if math.Abs(SumOuterPadded(padded)-40.75) > 1e-12 {
		t.Fatalf("SumOuterPadded mismatch")
	}
	if math.Abs(DotF64Slices([]float64{1, 2, 3}, []float64{4, 5, 6})-32.0) > 1e-12 {
		t.Fatalf("DotF64Slices mismatch")
	}

	// 3. Unicode + NUL-bearing bytes + 70 KiB spill
	if s, err := EchoStr(""); err != nil || s != "" {
		t.Fatalf("EchoStr empty failed: %q %v", s, err)
	}
	uni := "مرحبا שלום 👨‍👩‍👧‍👦 👩🏽‍🔬 🏳️‍🌈 e\u0301 血液プラズマ"
	if s, err := EchoStr(uni); err != nil || s != uni {
		t.Fatalf("EchoStr unicode failed: %q %v", s, err)
	}
	if n, err := StrByteLen(uni); err != nil || n != uint64(len(uni)) {
		t.Fatalf("StrByteLen failed: %d %v", n, err)
	}
	nulBytes := []byte{0, 65, 0, 255, 0, 127, 0}
	if rb, err := EchoBytes(nulBytes); err != nil || !bytes.Equal(rb, nulBytes) {
		t.Fatalf("EchoBytes failed: %v %v", rb, err)
	}
	spill, err := MakeSpillStr(70000, 'G')
	if err != nil || len(spill) != 70000 || spill != strings.Repeat("G", 70000) {
		t.Fatalf("MakeSpillStr failed: len=%d err=%v", len(spill), err)
	}
	if spillRt, err := EchoStr(spill); err != nil || spillRt != spill {
		t.Fatalf("EchoStr spill roundtrip failed: err=%v", err)
	}

	// 4. Deeply nested Option<Vec<Map<str, PayloadEnum>>> & typed errors
	emptyOut, err := EchoEnvelope(NestedEnvelope{Data: nil, Memo: nil, Flag: false})
	if err != nil || emptyOut.Data != nil || emptyOut.Memo != nil || emptyOut.Flag {
		t.Fatalf("empty envelope failed: %+v %v", emptyOut, err)
	}

	m := map[string]PayloadEnum{
		"empty": {Tag: 0},
		"pair":  {Tag: 1, IntPairLo: math.MinInt64, IntPairHi: math.MaxUint64},
		"flt":   {Tag: 2, FloatSpecialF32v: float32(math.NaN()), FloatSpecialF64v: neg0F64},
		"blob":  {Tag: 3, TextBlobText: uni, TextBlobBytes: nulBytes},
		"nested": {
			Tag:            4,
			NestedLeaf:     InnerLeaf{Label: "go:" + uni, Weight: -3.5, Raw: nulBytes},
			NestedPriority: PriorityCritical,
		},
	}
	vec := []map[string]PayloadEnum{m}
	memo := uni
	outEnv, err := EchoEnvelope(NestedEnvelope{Data: &vec, Memo: &memo, Flag: true})
	if err != nil || !outEnv.Flag || outEnv.Memo == nil || *outEnv.Memo != uni || outEnv.Data == nil || len(*outEnv.Data) != 1 {
		t.Fatalf("EchoEnvelope failed: %+v %v", outEnv, err)
	}
	rm := (*outEnv.Data)[0]
	if rm["pair"].IntPairLo != math.MinInt64 || rm["pair"].IntPairHi != math.MaxUint64 {
		t.Fatalf("pair mismatch: %+v", rm["pair"])
	}
	if !math.IsNaN(float64(rm["flt"].FloatSpecialF32v)) || math.Float64bits(rm["flt"].FloatSpecialF64v) != 0x8000000000000000 {
		t.Fatalf("flt mismatch: %+v", rm["flt"])
	}
	if rm["blob"].TextBlobText != uni || !bytes.Equal(rm["blob"].TextBlobBytes, nulBytes) {
		t.Fatalf("blob mismatch")
	}
	if rm["nested"].Tag != 4 || rm["nested"].NestedPriority != PriorityCritical || rm["nested"].NestedLeaf.Label != "go:"+uni || rm["nested"].NestedLeaf.Weight != -3.5 || !bytes.Equal(rm["nested"].NestedLeaf.Raw, nulBytes) {
		t.Fatalf("nested mismatch: %+v", rm["nested"])
	}

	if v, err := ValidateKey("go", 5); err != nil || v != "go=5" {
		t.Fatalf("ValidateKey ok failed: %q %v", v, err)
	}
	var ce *ConformanceError
	if _, err := ValidateKey("", 1); !errors.As(err, &ce) || ce.Kind != "EmptyKey" {
		t.Fatalf("expected EmptyKey, got %v", err)
	}
	if _, err := ValidateKey("k", -8); !errors.As(err, &ce) || ce.Kind != "NegativeInput" || ce.NegativeInputValue != -8 {
		t.Fatalf("expected NegativeInput, got %v", err)
	}
	if _, err := ValidateKey("k", 2000000); !errors.As(err, &ce) || ce.Kind != "Overflow" {
		t.Fatalf("expected Overflow, got %v", err)
	}

	// 5. Object lifecycle: cross-thread handoff, 4-goroutine parallel handles (-race), double-close, use-after-close, leak loop
	ctr, err := NewStressCounter("go", 10)
	if err != nil {
		t.Fatalf("NewStressCounter: %v", err)
	}
	for round := 0; round < 2; round++ {
		var hwg sync.WaitGroup
		hwg.Add(1)
		go func() {
			defer hwg.Done()
			for i := 0; i < 500; i++ {
				_ = ctr.Add(1)
			}
		}()
		hwg.Wait()
	}
	if ctr.Value() != 1010 {
		t.Fatalf("handoff Value = %d, want 1010", ctr.Value())
	}
	if lbl, err := ctr.Label(); err != nil || lbl != "go:1010" {
		t.Fatalf("Label = %q %v", lbl, err)
	}
	// Concurrent same-handle mutation + reads under -race: 4 goroutines x 250 Add(1)
	var sharedWG sync.WaitGroup
	for g := 0; g < 4; g++ {
		sharedWG.Add(1)
		go func() {
			defer sharedWG.Done()
			for i := 0; i < 250; i++ {
				_ = ctr.Add(1)
				if (i & 31) == 0 {
					_ = ctr.Value()
				}
			}
		}()
	}
	sharedWG.Wait()
	if ctr.Value() != 2010 {
		t.Fatalf("concurrent same-handle Value = %d, want 2010", ctr.Value())
	}
	if n, err := ctr.AppendNote(uni); err != nil || n != 1 {
		t.Fatalf("AppendNote = %d %v", n, err)
	}
	if notes, err := ctr.Notes(); err != nil || len(notes) != 1 || notes[0] != uni {
		t.Fatalf("Notes = %v %v", notes, err)
	}

	// 4 parallel goroutines each owning and dropping their own handle + concurrent wire/spill calls under -race
	var wg sync.WaitGroup
	errCh := make(chan error, 4)
	for g := 0; g < 4; g++ {
		wg.Add(1)
		tid := g
		go func() {
			defer wg.Done()
			name := fmt.Sprintf("go-%d", tid)
			local, err := NewStressCounter(name, int64(tid*100))
			if err != nil {
				errCh <- fmt.Errorf("tid %d create: %w", tid, err)
				return
			}
			defer func() { _ = local.Close() }()
			for i := 0; i < 250; i++ {
				_ = local.Add(1)
			}
			if v := local.Value(); v != int64(tid*100+250) {
				errCh <- fmt.Errorf("tid %d value=%d", tid, v)
				return
			}
			if s, err := EchoStr(uni); err != nil || s != uni {
				errCh <- fmt.Errorf("tid %d EchoStr: %v", tid, err)
				return
			}
			if sp, err := MakeSpillStr(5000, byte('A'+tid)); err != nil || len(sp) != 5000 {
				errCh <- fmt.Errorf("tid %d MakeSpillStr: len=%d err=%v", tid, len(sp), err)
				return
			}
		}()
	}
	wg.Wait()
	close(errCh)
	for e := range errCh {
		t.Fatalf("parallel goroutine failure: %v", e)
	}

	// Double-close safe
	_ = ctr.Close()
	_ = ctr.Close()
	if _, err := ctr.Label(); err == nil {
		t.Fatalf("expected error on use-after-close")
	}

	for i := int64(0); i < 1000; i++ {
		tmp, err := NewStressCounter("leak", i)
		if err != nil {
			t.Fatalf("leak loop create failed: %v", err)
		}
		if tmp.Add(1) != i+1 {
			t.Fatalf("leak loop add failed")
		}
		_ = tmp.Close()
	}

	// 6. Blood trap propagation & recovery
	if s, err := TriggerTrapWire(0, "ok"); err != nil || s != "ok:ok" {
		t.Fatalf("TriggerTrapWire(0) failed: %q %v", s, err)
	}
	if _, err := TriggerTrapWire(1, "boom"); err == nil || !strings.Contains(strings.ToLower(err.Error()), "trap") {
		t.Fatalf("expected Blood trap error, got %v", err)
	}
	if s, err := TriggerTrapWire(0, "recovered"); err != nil || s != "ok:recovered" {
		t.Fatalf("post-trap recovery failed: %q %v", s, err)
	}
}
