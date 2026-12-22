package main

import (
	"bufio"
	"bytes"
	"crypto/hmac"
	"crypto/sha3"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"hash"
	"io"
	"os"
	"unicode/utf8"

	"golang.org/x/crypto/argon2"
)

const (
	maxInputBytes = 64 * 1024
	minMemoryKiB  = 8
	maxMemoryKiB  = 256 * 1024
	maxIterations = 64
	maxPassword   = 1024
	maxTranscript = 8192
	saltBytes     = 16
	keyBytes      = 64
)

var errInvalidRequest = errors.New("invalid NDW4 derivation request")

type deriveRequest struct {
	Password    string `json:"password"`
	Salt        string `json:"salt"`
	Iterations  int    `json:"iterations"`
	MemoryKiB   int    `json:"memoryKiB"`
	AuthMessage string `json:"authMessage"`
}

type deriveResponse struct {
	Proof           string `json:"proof"`
	ServerSignature string `json:"serverSignature"`
	SignatureProof  string `json:"signatureProof"`
}

func main() {
	if err := run(os.Stdin, os.Stdout); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run(input io.Reader, output io.Writer) error {
	line := bufio.NewScanner(input)
	line.Buffer(make([]byte, 4096), maxInputBytes)
	if !line.Scan() {
		return errInvalidRequest
	}
	// Windows PowerShell 5.1 may prepend the UTF-8 preamble when it
	// creates the redirected input stream, even for an ASCII line.
	encoded := bytes.TrimPrefix(line.Bytes(), []byte("\ufeff"))
	payload := make([]byte, base64.StdEncoding.DecodedLen(len(encoded)))
	n, decodeErr := base64.StdEncoding.Strict().Decode(payload, encoded)
	clear(encoded)
	defer clear(payload)
	if decodeErr != nil || !utf8.Valid(payload[:n]) {
		return errInvalidRequest
	}
	var request deriveRequest
	if err := json.Unmarshal(payload[:n], &request); err != nil {
		return errInvalidRequest
	}
	result, err := derive(request)
	if err != nil {
		return err
	}
	if err := json.NewEncoder(output).Encode(result); err != nil {
		return errors.New("could not write NDW4 derivation result")
	}
	return nil
}

func derive(request deriveRequest) (deriveResponse, error) {
	if request.Iterations < 1 || request.Iterations > maxIterations ||
		request.MemoryKiB < minMemoryKiB || request.MemoryKiB > maxMemoryKiB ||
		len(request.Password) == 0 || len(request.Password) > maxPassword ||
		len(request.AuthMessage) == 0 || len(request.AuthMessage) > maxTranscript {
		return deriveResponse{}, errInvalidRequest
	}
	salt, err := base64.StdEncoding.Strict().DecodeString(request.Salt)
	if err != nil || len(salt) != saltBytes {
		return deriveResponse{}, errInvalidRequest
	}
	password := []byte(request.Password)
	key := argon2.IDKey(password, salt, uint32(request.Iterations), uint32(request.MemoryKiB), 1, keyBytes)
	clear(password)
	defer clear(key)
	clientKey := hashMessage(key, "NDW4 Interactive Client Key")
	defer clear(clientKey)
	serverKey := hashMessage(key, "NDW4 Interactive Server Key")
	defer clear(serverKey)
	storedKey := sha3.Sum512(clientKey)
	defer clear(storedKey[:])
	signature := base64.StdEncoding.EncodeToString(hashMessage(serverKey, request.AuthMessage))
	return deriveResponse{
		Proof:           makeProof(clientKey, storedKey[:], request.AuthMessage),
		ServerSignature: signature,
		SignatureProof:  makeProof(clientKey, storedKey[:], request.AuthMessage+";signature4="+signature),
	}, nil
}

func hashMessage(key []byte, message string) []byte {
	mac := hmac.New(func() hash.Hash { return sha3.New512() }, key)
	_, _ = io.WriteString(mac, message)
	return mac.Sum(nil)
}

func makeProof(clientKey, storedKey []byte, message string) string {
	proof := hashMessage(storedKey, message)
	defer clear(proof)
	for i := range proof {
		proof[i] ^= clientKey[i]
	}
	return base64.StdEncoding.EncodeToString(proof)
}
