package mpd

import "testing"

func TestValidateStreamURL(t *testing.T) {
	tests := []struct {
		name    string
		raw     string
		wantErr bool
	}{
		{name: "http", raw: "http://example.com/stream.mp3"},
		{name: "https", raw: "https://example.com/stream.mp3"},
		{name: "empty", raw: "", wantErr: true},
		{name: "file", raw: "file:///etc/passwd", wantErr: true},
		{name: "shell newline", raw: "https://example.com/a\nreboot", wantErr: true},
	}

	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			err := ValidateStreamURL(test.raw)
			if test.wantErr && err == nil {
				t.Fatal("expected error")
			}
			if !test.wantErr && err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
		})
	}
}

func TestParseStatusOutputParsesVolumeFromMPCStatusLine(t *testing.T) {
	status := parseStatusOutput(`BBC Radio: BBC World Service Online
[playing] #1/1   0:44/0:00 (0%)
volume: 90%   repeat: off   random: off   single: off   consume: off`)

	if status.Current != "BBC Radio: BBC World Service Online" {
		t.Fatalf("current = %q", status.Current)
	}
	if status.State != "play" {
		t.Fatalf("state = %q", status.State)
	}
	if status.Volume == nil || *status.Volume != 90 {
		t.Fatalf("volume = %v, want 90", status.Volume)
	}
}

func TestParseStatusOutputParsesStandaloneVolumeOutput(t *testing.T) {
	status := parseStatusOutput("volume: 5%")

	if status.Volume == nil || *status.Volume != 5 {
		t.Fatalf("volume = %v, want 5", status.Volume)
	}
}

func TestParseStatusOutputIgnoresUnavailableVolume(t *testing.T) {
	status := parseStatusOutput("volume: n/a   repeat: off   random: off")

	if status.Volume != nil {
		t.Fatalf("volume = %v, want nil", *status.Volume)
	}
}

func TestEnrichStatusFromCurrentOutput(t *testing.T) {
	status := parseStatusOutput(`ANTENNE THÜRINGEN MITTE: MYLES SMITH & NIALL HORAN - DRIVE SAFE
[playing] #1/1   2:10/0:00 (0%)
volume: 90%   repeat: off   random: off   single: off   consume: off`)

	enrichStatusFromCurrentOutput(
		&status,
		"MYLES SMITH & NIALL HORAN - DRIVE SAFE\tANTENNE THÜRINGEN MITTE\thttps://edge65.streamonkey.net/antthue-mitte",
	)

	if status.Current != "ANTENNE THÜRINGEN MITTE" {
		t.Fatalf("current = %q", status.Current)
	}
	if status.CurrentTitle != "MYLES SMITH & NIALL HORAN - DRIVE SAFE" {
		t.Fatalf("current title = %q", status.CurrentTitle)
	}
	if status.CurrentURL != "https://edge65.streamonkey.net/antthue-mitte" {
		t.Fatalf("current url = %q", status.CurrentURL)
	}
}

func TestEnrichStatusFromCurrentOutputKeepsFieldsWithBlankTitle(t *testing.T) {
	status := Status{MPDOnline: true, State: "play"}

	enrichStatusFromCurrentOutput(
		&status,
		"\tStation Name\thttps://example.com/stream.mp3\n",
	)

	if status.CurrentTitle != "" {
		t.Fatalf("current title = %q, want empty", status.CurrentTitle)
	}
	if status.Current != "Station Name" {
		t.Fatalf("current = %q", status.Current)
	}
	if status.CurrentURL != "https://example.com/stream.mp3" {
		t.Fatalf("current url = %q", status.CurrentURL)
	}
}
