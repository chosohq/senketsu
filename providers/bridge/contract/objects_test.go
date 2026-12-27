package contract

import (
	"encoding/base64"
	"math"
	"strings"
	"testing"
)

func TestSelectionBounds(t *testing.T) {
	for _, r := range []ByteRange{
		{}, {Length: -1}, {Offset: -1, Length: 1}, {Length: MaxObjectBytes + 1},
		{Offset: math.MaxInt64, Length: 1}, {Offset: 1, Length: 1, Suffix: true},
	} {
		if r.Valid() {
			t.Fatal("accepted invalid range", r)
		}
	}
	for _, tc := range []struct {
		r                          ByteRange
		header, body, contentRange string
	}{
		{ByteRange{Offset: 1, Length: 3}, "bytes=1-3", "bcd", "bytes 1-3/6"},
		{ByteRange{Offset: 4, Length: 10}, "bytes=4-13", "ef", "bytes 4-5/6"},
		{ByteRange{Length: 3, Suffix: true}, "bytes=-3", "def", "bytes 3-5/6"},
		{ByteRange{Length: 10, Suffix: true}, "bytes=-10", "abcdef", "bytes 0-5/6"},
		{ByteRange{Offset: math.MaxInt64 - 1, Length: 1}, "bytes=9223372036854775806-9223372036854775806", "f", "bytes 9223372036854775806-9223372036854775806/9223372036854775807"},
	} {
		res, err := ReadObject(strings.NewReader(tc.body), 206, -1, tc.contentRange, &tc.r)
		if !tc.r.Valid() || tc.r.Header() != tc.header || err != nil || res.Data != base64.StdEncoding.EncodeToString([]byte(tc.body)) {
			t.Fatal("wrong bytes for", tc.header)
		}
	}
}

func TestSelectionNeverAcceptsWrongBytes(t *testing.T) {
	r := ByteRange{Offset: 1, Length: 3}
	for _, tc := range []struct {
		status             int
		length             int64
		contentRange, body string
	}{
		{200, 3, "bytes 1-3/6", "bcd"}, {206, 3, "", "bcd"},
		{206, 3, "bytes 0-2/6", "abc"}, {206, 3, "bytes 1-3/*", "bcd"},
		{206, 3, "bytes 1-3/3", "bcd"}, {206, 3, "bytes 1-3/6x", "bcd"},
		{206, 3, "bytes 1-3/9223372036854775808", "bcd"},
		{206, 2, "bytes 1-3/6", "bcd"}, {206, -1, "bytes 1-3/6", "bc"},
		{206, -1, "bytes 1-3/6", "bcde"},
	} {
		out, err := ReadObject(strings.NewReader(tc.body), tc.status, tc.length, tc.contentRange, &r)
		if err != ErrUnavailable || out.Data != "" {
			t.Fatal("mismatched range leaked bytes")
		}
	}
}
