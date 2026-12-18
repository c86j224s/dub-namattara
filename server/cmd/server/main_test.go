package main

import (
	"slices"
	"testing"
)

func TestValidateListenAddr(t *testing.T) {
	t.Run("accepts explicit IPv4 and IPv6 addresses", func(t *testing.T) {
		cases := []struct {
			input string
			want  string
		}{
			{input: "127.0.0.1:8787", want: "127.0.0.1:8787"},
			{input: " 100.64.10.20:8787 ", want: "100.64.10.20:8787"},
			{input: "[::1]:8787", want: "[::1]:8787"},
			{input: "[fd7a:115c:a1e0::1]:8787", want: "[fd7a:115c:a1e0::1]:8787"},
		}
		for _, tc := range cases {
			got, err := validateListenAddr(tc.input)
			if err != nil {
				t.Fatalf("validateListenAddr(%q) unexpected error: %v", tc.input, err)
			}
			if got != tc.want {
				t.Fatalf("validateListenAddr(%q) = %q, want %q", tc.input, got, tc.want)
			}
		}
	})

	t.Run("rejects wildcard, hostname, empty, or malformed addresses", func(t *testing.T) {
		invalid := []string{
			"",
			":8787",
			"0.0.0.0:8787",
			"[::]:8787",
			"localhost:8787",
			"127.0.0.1",
			"127.0.0.1:0",
			"127.0.0.1:70000",
			"127.0.0.1:abc",
		}
		for _, tc := range invalid {
			if got, err := validateListenAddr(tc); err == nil {
				t.Fatalf("validateListenAddr(%q) = %q, expected error", tc, got)
			}
		}
	})
}

func TestParseListenAddrs(t *testing.T) {
	t.Run("accepts single, dual, deduplicated, and IPv4+IPv6 lists", func(t *testing.T) {
		cases := []struct {
			input string
			want  []string
		}{
			{
				input: "127.0.0.1:8787",
				want:  []string{"127.0.0.1:8787"},
			},
			{
				input: "127.0.0.1:8787, 100.64.10.20:8787",
				want:  []string{"127.0.0.1:8787", "100.64.10.20:8787"},
			},
			{
				input: "127.0.0.1:8787,100.64.10.20:8787,127.0.0.1:8787",
				want:  []string{"127.0.0.1:8787", "100.64.10.20:8787"},
			},
			{
				input: "100.64.10.20:8787,[::1]:8787",
				want:  []string{"100.64.10.20:8787", "[::1]:8787"},
			},
		}
		for _, tc := range cases {
			got, err := parseListenAddrs(tc.input)
			if err != nil {
				t.Fatalf("parseListenAddrs(%q) unexpected error: %v", tc.input, err)
			}
			if !slices.Equal(got, tc.want) {
				t.Fatalf("parseListenAddrs(%q) = %v, want %v", tc.input, got, tc.want)
			}
		}
	})

	t.Run("rejects empty or invalid entries in list", func(t *testing.T) {
		invalid := []string{
			"",
			"   ",
			"127.0.0.1:8787,",
			"127.0.0.1:8787,0.0.0.0:8787",
			"100.64.10.20:8787,localhost:8787",
			"127.0.0.1:8787,:8787",
			"127.0.0.1:8787,100.64.10.20:99999",
		}
		for _, tc := range invalid {
			if got, err := parseListenAddrs(tc); err == nil {
				t.Fatalf("parseListenAddrs(%q) = %v, expected error", tc, got)
			}
		}
	})
}

func TestLocalMCPBaseURL(t *testing.T) {
	cases := []struct {
		addrs []string
		want  string
	}{
		{addrs: nil, want: "http://127.0.0.1:8787/mcp"},
		{addrs: []string{"127.0.0.1:8787"}, want: "http://127.0.0.1:8787/mcp"},
		{addrs: []string{"100.64.10.20:8787"}, want: "http://100.64.10.20:8787/mcp"},
		{addrs: []string{"127.0.0.1:8787", "100.64.10.20:8787"}, want: "http://127.0.0.1:8787/mcp"},
		{addrs: []string{"100.64.10.20:8787", "127.0.0.1:8787"}, want: "http://127.0.0.1:8787/mcp"},
		{addrs: []string{"[::1]:8787"}, want: "http://[::1]:8787/mcp"},
	}
	for _, tc := range cases {
		if got := localMCPBaseURL(tc.addrs); got != tc.want {
			t.Fatalf("localMCPBaseURL(%v) = %q, want %q", tc.addrs, got, tc.want)
		}
	}
}
