package main

import (
	"errors"
	"fmt"
	"strings"
)

// Only named editing/navigation keys. Printable text goes through insertText.
var keyCodes = map[string]int{
	"Backspace": 8, "Tab": 9, "Enter": 13, "Escape": 27, "Space": 32,
	"PageUp": 33, "PageDown": 34, "End": 35, "Home": 36, "Delete": 46,
	"ArrowLeft": 37, "ArrowUp": 38, "ArrowRight": 39, "ArrowDown": 40,
}

func (p observedTab) sendKeyboard(a controlAction) error {
	if a.op == "insert" {
		return p.cdp("Input.insertText", map[string]any{"text": a.value}, nil)
	}
	code, shift := strings.CutPrefix(a.value, "Shift+")
	key, text := code, ""
	switch code {
	case "Enter":
		text = "\r"
	case "Space":
		key, text = " ", " "
	}
	params := map[string]any{"type": "rawKeyDown", "key": key, "code": code, "windowsVirtualKeyCode": keyCodes[code]}
	if shift {
		params["modifiers"] = 8
	}
	if text != "" {
		params["type"], params["text"] = "keyDown", text
	}
	down := p.cdp("Input.dispatchKeyEvent", params, nil)
	// Delivery can succeed even if the reply is lost. Release once, never replay.
	params["type"] = "keyUp"
	delete(params, "text")
	up := p.cdp("Input.dispatchKeyEvent", params, nil)
	return errors.Join(down, up)
}

func (p observedTab) keyboardAction(contextID int, a controlAction, watched bool) (*waitResult, error) {
	if err := p.sendKeyboard(a); err != nil {
		return nil, fmt.Errorf("unknown keyboard outcome; observe before retrying: %w", err)
	}
	if !watched {
		return nil, nil
	}
	var result waitResult
	if err := p.script(contextID, finishKeyboardWait, &result); err != nil || (result.Status != "matched" && result.Status != "timeout") {
		return nil, errors.New("keyboard input dispatched but wait interrupted; observe before retrying")
	}
	return &result, nil
}
