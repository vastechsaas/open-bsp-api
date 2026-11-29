package main

import (
	"context"
	"errors"
	"net/http"
	"os"
	"strings"
	"time"
)

// Probe a nonexistent session, never an operation that pairs or sends a message.
// The upstream handler authenticates before answering 404. This checks process
// and token health only, not WhatsApp connectivity or backend readiness.
func check(ctx context.Context, client *http.Client, endpoint, token string) error {
	if len(token) < 32 || strings.TrimSpace(token) != token {
		return errors.New("bridge token missing or invalid")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return errors.New("invalid health endpoint")
	}
	req.Header.Set("Authorization", "Bearer "+token)
	res, err := client.Do(req)
	if err != nil {
		return errors.New("bridge unavailable")
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusNotFound {
		return errors.New("unexpected bridge health response")
	}
	return nil
}

func main() {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	client := &http.Client{
		Timeout:   3 * time.Second,
		Transport: &http.Transport{Proxy: nil},
		CheckRedirect: func(_ *http.Request, _ []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	if check(ctx, client, "http://127.0.0.1:8081/sessions/__openbsp_health_probe__", os.Getenv("BRIDGE_TOKEN")) != nil {
		// Do not print response bodies, headers, URLs or token values.
		os.Exit(1)
	}
}
