package main

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"os"
	"path/filepath"
	"testing"
)

func generateTestServiceAccountPEM(t *testing.T) string {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate rsa key: %v", err)
	}
	der, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		t.Fatalf("marshal pkcs8: %v", err)
	}
	return string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}))
}

func TestInitCalendarServiceEnforcesServiceAccountType(t *testing.T) {
	dir := t.TempDir()

	saPath := filepath.Join(dir, "sa.json")
	saJSON, err := json.Marshal(map[string]string{
		"type":         "service_account",
		"project_id":   "test-project",
		"private_key":  generateTestServiceAccountPEM(t),
		"client_email": "bot@test-project.iam.gserviceaccount.com",
		"token_uri":    "https://oauth2.googleapis.com/token",
	})
	if err != nil {
		t.Fatalf("marshal sa json: %v", err)
	}
	if err := os.WriteFile(saPath, saJSON, 0o600); err != nil {
		t.Fatalf("write sa json: %v", err)
	}

	srv, err := initCalendarService(saPath)
	if err != nil {
		t.Fatalf("expected service_account credentials to initialize cleanly, got error: %v", err)
	}
	if srv == nil {
		t.Fatal("expected non-nil calendar service")
	}

	userPath := filepath.Join(dir, "authorized_user.json")
	userJSON, err := json.Marshal(map[string]string{
		"type":          "authorized_user",
		"client_id":     "test-client-id",
		"client_secret": "test-client-secret",
		"refresh_token": "test-refresh-token",
	})
	if err != nil {
		t.Fatalf("marshal authorized_user json: %v", err)
	}
	if err := os.WriteFile(userPath, userJSON, 0o600); err != nil {
		t.Fatalf("write authorized_user json: %v", err)
	}

	if _, err := initCalendarService(userPath); err == nil {
		t.Fatal("expected authorized_user credentials to be rejected when ServiceAccount type is enforced")
	}

	if _, err := initCalendarService(filepath.Join(dir, "missing.json")); err == nil {
		t.Fatal("expected missing credentials file to return an error")
	}
}
