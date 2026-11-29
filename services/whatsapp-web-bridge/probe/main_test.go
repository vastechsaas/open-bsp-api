package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestProbeAuthenticationAndStatus(t *testing.T) {
	token := strings.Repeat("a", 64)
	for _, status := range []int{404, 200, 401, 403, 429, 500, 503} {
		t.Run(http.StatusText(status), func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Method != http.MethodGet || r.Header.Get("Authorization") != "Bearer "+token || r.URL.Path != "/sessions/probe" {
					t.Error("unexpected probe request")
				}
				w.WriteHeader(status)
			}))
			defer server.Close()
			err := check(context.Background(), server.Client(), server.URL+"/sessions/probe", token)
			if (err == nil) != (status == 404) {
				t.Fatalf("unexpected health result for HTTP %d", status)
			}
		})
	}
}

func TestProbeRejectsMissingTokenWithoutRequest(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		t.Error("must not request with invalid credentials")
	}))
	defer server.Close()
	for _, token := range []string{"", "short", strings.Repeat("b", 32) + "\n"} {
		if check(context.Background(), server.Client(), server.URL, token) == nil {
			t.Fatal("invalid token accepted")
		}
	}
}

func TestProbeHonorsCancellation(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	client := &http.Client{Timeout: time.Second}
	if check(ctx, client, "http://127.0.0.1:1", strings.Repeat("c", 64)) == nil {
		t.Fatal("cancelled probe accepted")
	}
}
