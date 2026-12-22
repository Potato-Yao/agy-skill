// A native argv probe for the PowerShell tests. Like agy, this is a Go
// executable: no intermediate shell gets to reinterpret quotes or backslashes.
package main

import (
	"encoding/json"
	"io"
	"os"
	"strconv"
)

func main() {
	if code, err := strconv.Atoi(os.Getenv("MOCK_EXIT_CODE")); err == nil {
		os.Exit(code)
	}
	cwd, _ := os.Getwd()
	var input []byte
	if os.Getenv("MOCK_READ_STDIN") == "1" {
		input, _ = io.ReadAll(os.Stdin)
	}
	json.NewEncoder(os.Stdout).Encode(map[string]any{
		"cwd": cwd, "args": os.Args[1:], "stdin": string(input),
	})
}
