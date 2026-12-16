package main

import (
	"errors"
	"fmt"
	"strings"
	"time"
)

const (
	defaultWaitMS = 2000
	maxWaitMS     = 7500
)

type changeWait struct {
	Selector  string `json:"selector"`
	State     string `json:"state"`
	Text      string `json:"text,omitempty"`
	TimeoutMS int    `json:"timeout_ms"`
}

type waitResult struct {
	Status    string `json:"status"`
	ElapsedMS int    `json:"elapsed_ms"`
}

func waitProperties() map[string]any {
	return map[string]any{
		"selector": stringSchema("Top-document CSS selector. Use a narrow scope."),
		"state": map[string]any{"type": "string", "enum": []string{"changed", "visible", "hidden"}, "default": "changed",
			"description": "Next matching subtree mutation or match-set change; visible/hidden also check immediately."},
		"text":       stringSchema("Only with visible: literal, case-sensitive substring of rendered text."),
		"timeout_ms": map[string]any{"type": "integer", "minimum": 1, "maximum": maxWaitMS, "default": defaultWaitMS},
	}
}

func parseWait(name string, args map[string]any) (*changeWait, error) {
	if name == "act" {
		raw, ok := args["wait_for"]
		if !ok {
			return nil, nil
		}
		if _, exists := args["settle_ms"]; exists {
			return nil, errors.New("wait_for replaces settle_ms; choose one")
		}
		args, ok = raw.(map[string]any)
		if !ok {
			return nil, errors.New("wait_for must be an object")
		}
	} else if name != "wait_for_change" {
		return nil, nil
	}
	for k := range args {
		switch k {
		case "selector", "state", "text", "timeout_ms":
			continue
		case "tab_id", "since":
			if name == "wait_for_change" {
				continue
			}
		}
		return nil, errors.New("unknown wait field")
	}
	w := &changeWait{State: "changed", TimeoutMS: defaultWaitMS}
	w.Selector, _ = args["selector"].(string)
	if strings.TrimSpace(w.Selector) == "" || len(w.Selector) > 1024 {
		return nil, errors.New("selector must be a nonempty CSS selector of at most 1024 bytes")
	}
	if raw, ok := args["state"]; ok {
		w.State, _ = raw.(string)
		if w.State != "changed" && w.State != "visible" && w.State != "hidden" {
			return nil, errors.New("state must be changed, visible or hidden")
		}
	}
	if raw, ok := args["text"]; ok {
		w.Text, _ = raw.(string)
		if w.State != "visible" || w.Text == "" || len(w.Text) > 1024 {
			return nil, errors.New("text requires visible and a nonempty string of at most 1024 bytes")
		}
	}
	if _, ok := args["timeout_ms"]; ok {
		ms, err := requiredIntArg(args, "timeout_ms")
		if err != nil || ms < 1 || ms > maxWaitMS {
			return nil, fmt.Errorf("timeout_ms must be an integer from 1 to %d", maxWaitMS)
		}
		w.TimeoutMS = ms
	}
	return w, nil
}

func (p observedTab) wait(contextID int, w *changeWait, action ...any) (*waitResult, error) {
	// Bound a throttled or frozen renderer independently of its own timers.
	runner := *p.runner
	runner.options.timeout = min(runner.options.timeout, time.Duration(w.TimeoutMS)*time.Millisecond+time.Second)
	p.runner = &runner
	var result waitResult
	if err := p.script(contextID, waitForChange, &result, w, action); err != nil {
		if len(action) != 0 {
			return nil, fmt.Errorf("unknown action outcome; observe before retrying: %w", err)
		}
		return nil, err
	}
	switch result.Status {
	case "matched", "timeout", "armed":
		return &result, nil
	case "invalid_selector":
		return nil, errors.New("invalid CSS selector")
	case "blocked", "option", "stale":
		return nil, actionError(result.Status)
	default:
		return nil, errors.New("invalid wait result; observe before retrying")
	}
}
