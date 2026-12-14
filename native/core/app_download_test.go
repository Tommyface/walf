package core

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func downloadTestManager(t *testing.T) *nativeDownloads {
	t.Helper()
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(engine.downloads.close)
	return engine.downloads
}

func downloadTestInput(count int) nativeInput {
	input := nativeInput{Drama: nativeDrama{ID: "dsd:100", Source: "dsd", Title: "合成下载测试"}, Quality: 1080}
	for index := 1; index <= count; index++ {
		input.Entries = append(input.Entries, nativeDownloadEpisode{Index: index,
			Chapter: Chapter{ID: strconv.Itoa(index), CurrentEpisode: json.RawMessage(strconv.Itoa(index))}})
	}
	return input
}

func waitDownloads(t *testing.T, manager *nativeDownloads, predicate func([]nativeDownloadJob) bool) []nativeDownloadJob {
	t.Helper()
	deadline := time.Now().Add(6 * time.Second)
	for time.Now().Before(deadline) {
		jobs, err := manager.snapshot()
		if err != nil {
			t.Fatal(err)
		}
		if predicate(jobs) {
			return jobs
		}
		time.Sleep(10 * time.Millisecond)
	}
	jobs, _ := manager.snapshot()
	t.Fatalf("download queue did not settle: %+v", jobs)
	return nil
}

func TestNativeDownloadRangeResumeAndAddressIsolation(t *testing.T) {
	data := bytes.Repeat([]byte("0123456789abcdef"), 65536)
	var mu sync.Mutex
	var ranges, validators []string
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		ranges = append(ranges, r.Header.Get("Range"))
		validators = append(validators, r.Header.Get("If-Range"))
		mu.Unlock()
		w.Header().Set("ETag", "\"v1\"")
		http.ServeContent(w, r, "media.mp4", time.Time{}, bytes.NewReader(data))
	}))
	t.Cleanup(upstream.Close)
	manager := downloadTestManager(t)
	target := filepath.Join(manager.root, "range.mp4")
	address := upstream.URL + "/media.mp4"
	ctx, cancel := context.WithCancel(context.Background())
	if _, err := manager.downloadFile(ctx, address, "", target, false, func(n, total int64) {
		if n >= 4096 {
			cancel()
		}
	}); err == nil {
		t.Fatal("interrupted download marked complete")
	}
	part, err := os.Stat(target + ".part")
	if err != nil || part.Size() <= 0 || part.Size() >= int64(len(data)) {
		t.Fatalf("no resumable partial: %v", err)
	}
	if _, err := manager.downloadFile(context.Background(), address, "", target, false, func(int64, int64) {}); err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	if len(ranges) != 2 || ranges[1] != fmt.Sprintf("bytes=%d-", part.Size()) || validators[1] != "\"v1\"" {
		t.Fatalf("resume headers: %v %v", ranges, validators)
	}
	mu.Unlock()
	got, _ := os.ReadFile(target)
	if !bytes.Equal(got, data) {
		t.Fatal("range resume corrupted media")
	}
	if _, err := manager.downloadFile(context.Background(), upstream.URL+"/other.mp4", "", target, false, func(int64, int64) {}); err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	defer mu.Unlock()
	if len(ranges) != 3 || ranges[2] != "" {
		t.Fatal("a different address reused old bytes")
	}
}

func TestNativeDownloadRangeServersCannotMixFiles(t *testing.T) {
	for _, mode := range []string{"ignored", "changed", "invalid", "no-validator", "range-rejected"} {
		t.Run(mode, func(t *testing.T) {
			data := []byte("a-completely-new-synthetic-file")
			var requests atomic.Int32
			upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				requests.Add(1)
				w.Header().Set("Content-Type", "video/mp4")
				w.Header().Set("ETag", "\"new\"")
				if r.Header.Get("Range") != "" {
					switch mode {
					case "changed", "invalid":
						start := 4
						if mode == "invalid" {
							start = 5
						}
						w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, len(data)-1, len(data)))
						w.Header().Set("Content-Length", strconv.Itoa(len(data)-start))
						w.WriteHeader(http.StatusPartialContent)
						_, _ = w.Write(data[start:])
						return
					case "range-rejected":
						w.WriteHeader(http.StatusRequestedRangeNotSatisfiable)
						return
					case "no-validator":
						t.Error("resumed without a validator")
					}
				}
				_, _ = w.Write(data)
			}))
			t.Cleanup(upstream.Close)
			manager := downloadTestManager(t)
			target := filepath.Join(manager.root, "resume.mp4")
			metadata := nativeDownloadFileState{URL: upstream.URL + "/media", Validator: "\"old\"", Total: int64(len(data))}
			if mode == "no-validator" {
				metadata.Validator = ""
			}
			encoded, _ := json.Marshal(metadata)
			if err := os.WriteFile(target+".json", encoded, 0600); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(target+".part", []byte("OLD!"), 0600); err != nil {
				t.Fatal(err)
			}
			_, err := manager.downloadFile(context.Background(), metadata.URL, "", target, false, func(int64, int64) {})
			if mode == "invalid" {
				if err == nil {
					t.Fatal("accepted an invalid range")
				}
				partial, _ := os.ReadFile(target + ".part")
				if string(partial) != "OLD!" {
					t.Fatal("invalid range modified the partial")
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			got, _ := os.ReadFile(target)
			if !bytes.Equal(got, data) {
				t.Fatalf("mixed old and new bytes: %q", got)
			}
			want := int32(1)
			if mode == "changed" || mode == "range-rejected" {
				want = 2
			}
			if requests.Load() != want {
				t.Fatalf("unexpected request count: %d", requests.Load())
			}
		})
	}
}

func TestNativeDownloadIncompleteMediaAndInvalidKeyStayIncomplete(t *testing.T) {
	for _, mode := range []string{"truncated", "html", "json", "key", "encoded"} {
		t.Run(mode, func(t *testing.T) {
			upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch mode {
				case "truncated":
					w.Header().Set("Content-Length", "999")
				case "html":
					w.Header().Set("Content-Type", "text/html")
				case "json":
					w.Header().Set("Content-Type", "application/json")
				case "encoded":
					w.Header().Set("Content-Encoding", "gzip")
				}
				_, _ = w.Write([]byte("invalid-short-content"))
			}))
			t.Cleanup(upstream.Close)
			manager := downloadTestManager(t)
			target := filepath.Join(manager.root, "incomplete.mp4")
			_, err := manager.downloadFile(context.Background(), upstream.URL, "", target, mode == "key", func(int64, int64) {})
			if err == nil {
				t.Fatal("invalid media marked completed")
			}
			if _, err := os.Stat(target); !os.IsNotExist(err) {
				t.Fatal("incomplete media published")
			}
		})
	}
}

func TestNativeDownloadHLSBundleIncludesSelectedAudioKeysAndByteRanges(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/master.m3u8":
			fmt.Fprint(w, "#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"Main\",DEFAULT=YES,URI=\"audio.m3u8\"\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"Other\",URI=\"other.m3u8\"\n#EXT-X-STREAM-INF:BANDWIDTH=2000,RESOLUTION=1920x1080,AUDIO=\"audio\"\nhigh.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=1280x720,AUDIO=\"audio\"\nlow.m3u8\n")
		case "/low.m3u8":
			fmt.Fprint(w, "#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXT-X-KEY:METHOD=AES-128,URI=\"key\",IV=0x00000000000000000000000000000001\n#EXTINF:2,\n#EXT-X-BYTERANGE:4@0\nmedia.mp4\n#EXT-X-DISCONTINUITY\n#EXTINF:2,\n#EXT-X-BYTERANGE:4@4\nmedia.mp4\n#EXT-X-ENDLIST\n")
		case "/audio.m3u8":
			fmt.Fprint(w, "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\naudio.aac\n#EXT-X-ENDLIST\n")
		case "/key":
			_, _ = w.Write([]byte("0123456789abcdef"))
		case "/media.mp4", "/init.mp4", "/audio.aac":
			_, _ = w.Write([]byte("12345678"))
		default:
			t.Errorf("unselected HLS resource fetched: %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(upstream.Close)
	manager := downloadTestManager(t)
	job := downloadTestInput(1)
	record := nativeDownloadJob{ID: nativeDownloadID(job.Drama.ID, 1), Drama: job.Drama, Index: 1, Quality: 720}
	result, err := manager.transferMedia(context.Background(), record, providerMedia{URL: upstream.URL + "/master.m3u8"})
	if err != nil || result.file != "index.m3u8" || result.quality != 720 {
		t.Fatalf("bundle failed: %+v %v", result, err)
	}
	directory := filepath.Join(manager.root, record.ID)
	paths, _ := filepath.Glob(filepath.Join(directory, "*.m3u8"))
	if len(paths) != 3 {
		t.Fatalf("wrong playlist selection: %v", paths)
	}
	combined := ""
	for _, path := range paths {
		body, _ := os.ReadFile(path)
		combined += string(body)
		for _, line := range strings.Split(string(body), "\n") {
			var references []string
			if line != "" && !strings.HasPrefix(line, "#") {
				references = append(references, line)
			}
			for _, match := range nativePlaylistURI.FindAllStringSubmatch(line, -1) {
				references = append(references, match[1])
			}
			for _, reference := range references {
				if strings.Contains(reference, ":") || strings.Contains(reference, "/") {
					t.Fatalf("remote URI remained: %s", reference)
				}
				if _, err := os.Stat(filepath.Join(directory, reference)); err != nil {
					t.Fatalf("bundle resource missing: %s", reference)
				}
			}
		}
	}
	if !strings.Contains(combined, "#EXT-X-BYTERANGE:4@4") || !strings.Contains(combined, "#EXT-X-DISCONTINUITY") ||
		!strings.Contains(combined, "IV=0x00000000000000000000000000000001") {
		t.Fatal("lost HLS timeline/encryption metadata")
	}
	keys, _ := filepath.Glob(filepath.Join(directory, "*.key"))
	if len(keys) != 1 {
		t.Fatalf("missing key: %v", keys)
	}
	key, _ := os.ReadFile(keys[0])
	if string(key) != "0123456789abcdef" {
		t.Fatal("wrong key")
	}
}

func TestNativeDownloadHLSRejectsLiveAndUnsupportedEncryption(t *testing.T) {
	manager := downloadTestManager(t)
	for _, playlist := range []string{
		"#EXTM3U\n#EXTINF:2,\nseg.ts\n",
		"#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"key\"\n#EXTINF:2,\nseg.ts\n#EXT-X-ENDLIST\n",
		"#EXTM3U\n#EXT-X-DEFINE:NAME=\"host\",VALUE=\"x\"\n#EXTINF:2,\nseg.ts\n#EXT-X-ENDLIST\n",
	} {
		_, err := manager.downloadBundle(context.Background(), providerMedia{URL: "https://synthetic.test/index.m3u8", Playlist: playlist}, 0)
		if err == nil {
			t.Fatalf("accepted unsupported playlist: %s", playlist)
		}
	}
}
