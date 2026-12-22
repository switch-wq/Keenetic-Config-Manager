// Portable Windows launcher. All files are embedded at build time.
package main

import (
	"embed"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"unsafe"
)

//go:embed payload/*
var files embed.FS

func run() error {
	dir, err := os.MkdirTemp("", "KeeneticConfigManager-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	for _, name := range []string{"Keenetic-Config-Manager.ps1", "kcm-ndw4.exe", "Keenetic-Config-Manager.ico", "Go-LICENSE", "Go-PATENTS"} {
		data, err := files.ReadFile("payload/" + name)
		if err != nil {
			return err
		}
		if err := os.WriteFile(filepath.Join(dir, name), data, 0600); err != nil {
			return err
		}
	}
	systemRoot := os.Getenv("SystemRoot")
	if !filepath.IsAbs(systemRoot) {
		return errors.New("SystemRoot is unavailable")
	}
	ps := filepath.Join(systemRoot, "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
	cmd := exec.Command(ps, "-NoLogo", "-NoProfile", "-STA", "-ExecutionPolicy", "Bypass",
		"-File", filepath.Join(dir, "Keenetic-Config-Manager.ps1"))
	cmd.Dir = dir
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000} // CREATE_NO_WINDOW
	return cmd.Run()
}

func main() {
	if err := run(); err != nil {
		msg, _ := syscall.UTF16PtrFromString("Не удалось запустить Keenetic Config Manager. Проверьте доступ к временной папке и Windows PowerShell 5.1.\n\n" + err.Error())
		title, _ := syscall.UTF16PtrFromString("Keenetic Config Manager")
		syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW").Call(0,
			uintptr(unsafe.Pointer(msg)), uintptr(unsafe.Pointer(title)), 0x10)
		os.Exit(1)
	}
}
