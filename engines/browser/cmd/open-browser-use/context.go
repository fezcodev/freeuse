package main

import (
	"crypto/rand"
	"errors"
)

type evalContext struct {
	token, loader string
	world         int
}

// Let Chromium retain the bindings. The MCP process only keeps a document handle.
func (s *mcpServer) evaluateInContext(args, params map[string]any) (any, error) {
	tab := s.runner.currentTabID
	if _, ok := args["tab_id"]; ok {
		id, err := requiredIntArg(args, "tab_id")
		if err != nil {
			return nil, err
		}
		tab = id
	}
	if tab <= 0 {
		return nil, errors.New("a managed tab_id is required")
	}
	token, err := requiredStringArg(args, "context")
	if err != nil {
		return nil, err
	}
	ctx := s.contexts[tab]
	if token != "new" && ctx.token != token {
		return nil, errors.New("unknown tab context; start with context:new")
	}
	if _, err := requiredStringArg(params, "expression"); err != nil {
		return nil, err
	}
	for k := range params {
		switch k {
		case "expression", "awaitPromise", "returnByValue", "timeout", "replMode":
		default:
			return nil, errors.New("unsupported context parameter; omit context for raw CDP")
		}
	}
	if byValue, ok := params["returnByValue"]; ok && byValue != true {
		return nil, errors.New("context requires returnByValue")
	}
	p := observedTab{id: tab, runner: s.runner}
	// Each executeCdp request still checks session ownership and attachment in the extension.
	if token == "new" {
		if err := p.attach(); err != nil {
			return nil, err
		}
	}
	frame, err := p.frame()
	if err != nil || frame.LoaderID == "" {
		return nil, errors.New("missing top document")
	}
	if token == "new" {
		if s.contexts == nil {
			s.contexts = make(map[int]evalContext)
		}
		if len(s.contexts) >= maxObservedTabs && ctx.token == "" {
			return nil, errors.New("context tab limit reached; finalize tabs first")
		}
		ctx = evalContext{token: rand.Text(), loader: frame.LoaderID}
		ctx.world, err = p.worldIn(frame.ID, "freeuse-js-"+ctx.token)
		if err != nil {
			return nil, err
		}
		s.contexts[tab] = ctx
	} else if frame.LoaderID != ctx.loader {
		delete(s.contexts, tab)
		return nil, errors.New("document changed; start a new context")
	}
	params["contextId"], params["returnByValue"] = ctx.world, true
	if _, ok := params["awaitPromise"]; !ok {
		params["awaitPromise"] = true
	}
	if _, ok := params["replMode"]; !ok {
		params["replMode"] = true
	}
	var result map[string]any
	if err := p.cdp("Runtime.evaluate", params, &result); err != nil {
		delete(s.contexts, tab)
		return nil, errors.New("evaluation interrupted; check the tab before retrying")
	}
	return map[string]any{"context": ctx.token, "result": result}, nil
}
