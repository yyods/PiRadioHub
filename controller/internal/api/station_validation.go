package api

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

type StationValidationResult struct {
	Status      string
	Message     string
	ContentType string
	CheckedAt   string
}

func ValidateStationURL(ctx context.Context, raw string) (StationValidationResult, error) {
	if err := ValidateStationURLSyntax(raw); err != nil {
		return StationValidationResult{}, err
	}

	result := StationValidationResult{
		Status:    "ok",
		Message:   "reachable",
		CheckedAt: time.Now().UTC().Format(time.RFC3339),
	}

	contentType, statusCode, err := probeStation(ctx, raw, http.MethodHead)
	if statusCode == http.StatusMethodNotAllowed || statusCode == http.StatusNotImplemented {
		contentType, statusCode, err = probeStation(ctx, raw, http.MethodGet)
	}
	if err != nil {
		result.Status = "warning"
		result.Message = err.Error()
		return result, nil
	}
	result.ContentType = contentType
	if statusCode >= http.StatusBadRequest {
		result.Status = "warning"
		result.Message = fmt.Sprintf("probe returned HTTP %d", statusCode)
		return result, nil
	}
	if contentType == "" {
		result.Message = "reachable; content type was not provided"
	}
	return result, nil
}

func ValidateStationURLSyntax(raw string) error {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return errors.New("station URL is required")
	}
	if strings.ContainsAny(raw, "\x00\r\n") {
		return errors.New("station URL contains invalid characters")
	}
	parsed, err := url.Parse(raw)
	if err != nil {
		return err
	}
	if parsed.Scheme != "http" && parsed.Scheme != "https" {
		return errors.New("station URL must use http or https")
	}
	if parsed.Host == "" {
		return errors.New("station URL host is required")
	}
	return nil
}

func probeStation(ctx context.Context, raw, method string) (string, int, error) {
	probeCtx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()

	req, err := http.NewRequestWithContext(probeCtx, method, raw, nil)
	if err != nil {
		return "", 0, err
	}
	req.Header.Set("User-Agent", "PiRadioHub/0.1 station-validator")
	if method == http.MethodGet {
		req.Header.Set("Range", "bytes=0-0")
	}

	resp, err := stationValidationHTTPClient.Do(req)
	if err != nil {
		return "", 0, err
	}
	defer resp.Body.Close()
	if method == http.MethodGet {
		_, _ = io.CopyN(io.Discard, resp.Body, 512)
	}
	contentType := strings.TrimSpace(strings.Split(resp.Header.Get("Content-Type"), ";")[0])
	return contentType, resp.StatusCode, nil
}

var stationValidationHTTPClient = &http.Client{
	Timeout: 5 * time.Second,
}
