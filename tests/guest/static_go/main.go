// SPDX-License-Identifier: GPL-3.0-only
// Small static Go test program for Gate 1 (raw syscalls, no cgo).
package main

import (
	"fmt"
	"os"
	"os/exec"
	"strings"
)

func main() {
	fmt.Printf("static-go: uid=%d euid=%d\n", os.Getuid(), os.Geteuid())

	data, err := os.ReadFile("/etc/os-release")
	if err != nil {
		fmt.Printf("static-go: os-release=error:%v\n", err)
	} else {
		line := strings.SplitN(string(data), "\n", 2)[0]
		fmt.Printf("static-go: os-release=%s\n", line)
	}

	if st, err := os.Stat("/usr/bin/bash"); err == nil && !st.IsDir() {
		fmt.Printf("static-go: bash=present size=%d\n", st.Size())
	} else {
		fmt.Printf("static-go: bash=missing err=%v\n", err)
	}

	if wd, err := os.Getwd(); err == nil {
		fmt.Printf("static-go: wd=%s\n", wd)
	}

	if out, err := exec.Command("/bin/true").CombinedOutput(); err == nil {
		fmt.Printf("static-go: exec-bin-true=ok out=%q\n", string(out))
	} else {
		fmt.Printf("static-go: exec-bin-true=fail err=%v out=%q\n", err, string(out))
	}

	fmt.Println("static-go: done")
}
