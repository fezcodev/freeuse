package main

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"reflect"
	"slices"
	"strings"
	"time"
)

const (
	maxObservedTabs = 16
	maxSettleMS     = 1500
)

var errStaleRef = errors.New("stale_ref: control or document changed; call observe again")

type control struct {
	Ref      string   `json:"ref"`
	Role     string   `json:"role"`
	Label    string   `json:"label"`
	Ops      []string `json:"ops"`
	Disabled bool     `json:"disabled,omitempty"`
	Checked  string   `json:"checked,omitempty"`
	Expanded string   `json:"expanded,omitempty"`
	Selected string   `json:"selected,omitempty"`
	Filled   bool     `json:"filled,omitempty"`
	Options  []string `json:"options,omitempty"`
}

type observation struct {
	id         string
	contextID  int
	observedAt time.Time
	URL        string
	Title      string
	ReadyState string
	Truncated  bool
	Elements   []control
}

func (o *observation) result(tab int, since string, previous *observation) map[string]any {
	out := map[string]any{"tab_id": tab, "snapshot_id": o.id, "url": o.URL, "title": o.Title, "ready_state": o.ReadyState, "truncated": o.Truncated}
	if since == "" || previous == nil || previous.id != since {
		out["elements"] = o.Elements
		return out
	}
	old := make(map[string]control, len(previous.Elements))
	for _, el := range previous.Elements {
		old[el.Ref] = el
	}
	added, changed, removed := []control{}, []control{}, []string{}
	for _, el := range o.Elements {
		if before, ok := old[el.Ref]; !ok {
			added = append(added, el)
		} else if !reflect.DeepEqual(before, el) {
			changed = append(changed, el)
		}
		delete(old, el.Ref)
	}
	for _, el := range previous.Elements {
		if _, ok := old[el.Ref]; ok {
			removed = append(removed, el.Ref)
		}
	}
	out["diff"] = map[string]any{"since": since, "added": added, "changed": changed, "removed": removed}
	return out
}

type controlAction struct {
	ref, op, value string
	settleMS       int
}

func parseControlAction(args map[string]any, previous *observation) (controlAction, error) {
	a := controlAction{ref: optionalStringArg(args, "ref"), op: optionalStringArg(args, "op"), settleMS: 350}
	if a.ref == "" {
		return a, errors.New("ref is required")
	}
	switch a.op {
	case "click":
		if _, exists := args["value"]; exists {
			return a, errors.New("click takes no value")
		}
	case "fill", "select":
		value, ok := args["value"].(string)
		if !ok || len(value) > 8192 {
			return a, errors.New("value must be a string of at most 8192 bytes")
		}
		a.value = value
	default:
		return a, errors.New("op must be click, fill or select")
	}
	if _, exists := args["settle_ms"]; exists {
		ms, err := requiredIntArg(args, "settle_ms")
		if err != nil || ms < 0 || ms > maxSettleMS {
			return a, errors.New("settle_ms must be an integer from 0 to 1500")
		}
		a.settleMS = ms
	}
	if previous != nil {
		for _, el := range previous.Elements {
			if el.Ref != a.ref {
				continue
			}
			if !slices.Contains(el.Ops, a.op) {
				return a, errors.New("operation not available on this control")
			}
			return a, nil
		}
	}
	return a, errStaleRef
}

func (s *mcpServer) runObservationTool(name string, args map[string]any) (any, error) {
	tab := s.runner.currentTabID
	if _, exists := args["tab_id"]; exists {
		id, err := requiredIntArg(args, "tab_id")
		if err != nil {
			return nil, err
		}
		tab = id
	}
	if tab <= 0 {
		return nil, errors.New("a managed tab_id is required")
	}
	previous := s.observations[tab]
	var action controlAction
	var err error
	since := ""
	if name == "act" {
		action, err = parseControlAction(args, previous)
		if err != nil {
			return nil, err
		}
	} else if raw, ok := args["since"]; ok {
		var valid bool
		since, valid = raw.(string)
		if !valid {
			return nil, errors.New("since must be a snapshot_id string")
		}
	}
	// Invalidate before dispatch: a failed refresh must not leave reusable input.
	delete(s.observations, tab)
	page := observedTab{tab, s.runner}
	if err := page.attach(); err != nil {
		return nil, err
	}
	settled := false
	if name == "act" {
		if err := page.act(previous, action); err != nil {
			return nil, err
		}
		if action.settleMS > 0 {
			settled = page.settle(previous.contextID, action.settleMS)
		}
	}
	current, err := page.snapshot(previous)
	if err != nil {
		if name == "act" {
			return nil, fmt.Errorf("action dispatched but refresh failed; observe before retrying: %w", err)
		}
		return nil, err
	}
	if s.observations == nil {
		s.observations = make(map[int]*observation)
	}
	if len(s.observations) >= maxObservedTabs {
		oldest := tab
		for id, o := range s.observations {
			if oldest == tab || o.observedAt.Before(s.observations[oldest].observedAt) {
				oldest = id
			}
		}
		delete(s.observations, oldest)
	}
	s.observations[tab] = current
	out := current.result(tab, since, previous)
	if name == "act" {
		out["action"], out["settled"] = action.op, settled
	}
	return out, nil
}

type observedTab struct {
	id     int
	runner *actionRunner
}

func (p observedTab) rpc(method string, params map[string]any, out any) error {
	response, _, err := p.runner.invoke(method, params)
	if err != nil {
		return err
	}
	result, ok := response["result"]
	if response["error"] != nil || !ok || result == nil {
		return fmt.Errorf("browser rejected %s", method)
	}
	if out == nil {
		return nil
	}
	data, err := json.Marshal(result)
	if err != nil {
		return err
	}
	return json.Unmarshal(data, out)
}

func (p observedTab) attach() error {
	var tabs []struct {
		ID  int
		URL string
	}
	if err := p.rpc("getTabs", map[string]any{}, &tabs); err != nil {
		return err
	}
	for _, tab := range tabs {
		if tab.ID == p.id {
			if !strings.HasPrefix(tab.URL, "https://") && !strings.HasPrefix(tab.URL, "http://") {
				return errors.New("observe and act require an HTTP(S) page")
			}
			return p.rpc("attach", map[string]any{"tabId": p.id}, nil)
		}
	}
	return errors.New("tab not owned by this browser session")
}

func (p observedTab) cdp(method string, params map[string]any, out any) error {
	return p.rpc("executeCdp", map[string]any{"target": map[string]any{"tabId": p.id}, "method": method, "commandParams": params, "timeoutMs": p.runner.options.timeout.Milliseconds()}, out)
}

func (p observedTab) script(contextID int, function string, out any, args ...any) error {
	arguments := make([]map[string]any, len(args))
	for i, arg := range args {
		arguments[i] = map[string]any{"value": arg}
	}
	var response struct {
		ExceptionDetails json.RawMessage
		Result           struct{ Value json.RawMessage }
	}
	params := map[string]any{"functionDeclaration": function, "executionContextId": contextID, "arguments": arguments, "returnByValue": true, "awaitPromise": true}
	if err := p.cdp("Runtime.callFunctionOn", params, &response); err != nil {
		return err
	}
	if response.ExceptionDetails != nil || len(response.Result.Value) == 0 || string(response.Result.Value) == "null" {
		return errors.New("page script failed or document changed")
	}
	return json.Unmarshal(response.Result.Value, out)
}

func (p observedTab) snapshot(previous *observation) (*observation, error) {
	var tree struct {
		FrameTree struct{ Frame struct{ ID string } }
	}
	if err := p.cdp("Page.getFrameTree", map[string]any{}, &tree); err != nil {
		return nil, err
	}
	frame := tree.FrameTree.Frame.ID
	if frame == "" {
		return nil, errors.New("no top frame")
	}
	var world struct{ ExecutionContextID int }
	if err := p.cdp("Page.createIsolatedWorld", map[string]any{"frameId": frame, "worldName": "freeuse-observe"}, &world); err != nil {
		return nil, err
	}
	if world.ExecutionContextID <= 0 {
		return nil, errors.New("no isolated context")
	}
	baseline := ""
	if previous != nil {
		baseline = previous.id
	}
	o := &observation{id: rand.Text(), observedAt: time.Now(), contextID: world.ExecutionContextID}
	if err := p.script(o.contextID, observeControls, o, o.id, baseline); err != nil {
		return nil, err
	}
	if o.Elements == nil || len(o.Elements) > 150 || o.URL == "" {
		return nil, errors.New("invalid observation")
	}
	return o, nil
}

func (p observedTab) act(previous *observation, a controlAction) error {
	if err := p.cdp("Emulation.setFocusEmulationEnabled", map[string]any{"enabled": true}, nil); err != nil {
		return err
	}
	var status string
	if err := p.script(previous.contextID, performControl, &status, previous.id, a.ref, a.op, a.value); err != nil {
		return fmt.Errorf("stale_ref or unknown action outcome; observe before retrying: %w", err)
	}
	switch status {
	case "done":
		return nil
	case "blocked":
		return errors.New("control covered or offscreen; observe again")
	case "option":
		return errors.New("select option unavailable; observe again")
	default:
		return errStaleRef
	}
}

func (p observedTab) settle(contextID, ms int) bool {
	// Background timers may be throttled. Bound the socket wait independently.
	runner := *p.runner
	runner.options.timeout = min(runner.options.timeout, time.Duration(ms)*time.Millisecond+50*time.Millisecond)
	p.runner = &runner
	var quiet bool
	err := p.script(contextID, waitForDOMQuiet, &quiet, ms)
	return err == nil && quiet
}
