package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"testing"
)

func TestRunNDW4Fixture(t *testing.T) {
	request := deriveRequest{
		Password:   "fixture-only",
		Salt:       "MDEyMzQ1Njc4OWFiY2RlZg==",
		Iterations: 2,
		MemoryKiB:  8,
		AuthMessage: "login1=pcmt-fixture,nonce1=AAECAwQFBgcICQoLDA0ODw==;iter2=2,memcost2=8," +
			"nonce2=AAECAwQFBgcICQoLDA0ODw==EBESExQVFhcYGRobHB0eHw==,salt2=MDEyMzQ1Njc4OWFiY2RlZg==;" +
			"login3=pcmt-fixture,nonce3=AAECAwQFBgcICQoLDA0ODw==EBESExQVFhcYGRobHB0eHw==",
	}
	want := deriveResponse{
		Proof:           "juYWHrlfIKrFaKOWLM98ePdQntzWrjdEbp/+HHwXxtoJAyBu3/rZpU+95v4A0B5A4Y1G+0joFUShiDv7ecigYw==",
		ServerSignature: "pUQ+rJvVPb6KcQfW0sFWO2doxLx3BYUmgCjjFJtoFRZP1Wj1hjvvZMc5D0pbaoUzXbHP3XQfMLKdZt2SJAYyJQ==",
		SignatureProof:  "ZmbSUS9ozTMXhXVVUghc786EJ7S7amtbQ+jp50JppdWVF/6+PHZnUeRKHHY9GuQJ0FpQsLVHrUAslVIdhI7/5g==",
	}
	data, err := json.Marshal(request)
	if err != nil {
		t.Fatal(err)
	}
	for _, prefix := range []string{"", "\ufeff"} {
		var output bytes.Buffer
		input := prefix + base64.StdEncoding.EncodeToString(data) + "\r\n"
		if err := run(strings.NewReader(input), &output); err != nil {
			t.Fatalf("fixture with prefix %q: %v", prefix, err)
		}
		var got deriveResponse
		if err := json.Unmarshal(output.Bytes(), &got); err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("fixture mismatch for prefix %q", prefix)
		}
	}
}

func TestRunInvalidInput(t *testing.T) {
	fixtures := []string{
		"",
		"not a base64 request",
		strings.Repeat("A", maxInputBytes) + "\n",
		base64.StdEncoding.EncodeToString([]byte(`{"password":"secret","salt":"MDEyMzQ1Njc4OWFiY2RlZg==","iterations":0,"memoryKiB":8,"authMessage":"fixture"}`)),
		base64.StdEncoding.EncodeToString([]byte(`{"password":"secret","salt":"MDEyMzQ1Njc4OWFiY2RlZg==","iterations":1,"memoryKiB":262145,"authMessage":"fixture"}`)),
		base64.StdEncoding.EncodeToString([]byte(`{"password":"secret","salt":"AA==","iterations":1,"memoryKiB":8,"authMessage":"fixture"}`)),
	}
	for i, input := range fixtures {
		var output bytes.Buffer
		if err := run(strings.NewReader(input), &output); !errors.Is(err, errInvalidRequest) || output.Len() != 0 {
			t.Errorf("case %d did not fail with a generic error and empty output: %v", i, err)
		}
	}
}
