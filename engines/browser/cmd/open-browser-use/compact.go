package main

import (
	"encoding/json"
	"errors"
	"sort"
	"strings"
)

func snapshotBudget(args map[string]any) (int, error) {
	n, err := requiredIntArg(args, "budget_bytes")
	if err != nil || n < 1024 || n > 65536 {
		return 0, errors.New("budget_bytes must be an integer from 1024 to 65536")
	}
	return n, nil
}

func jsonSize(value any) int {
	b, _ := json.Marshal(value)
	return len(b)
}

// Rank for admission, then present in document order. Never shorten an actionable ref.
func (o *observation) fold(room int, actedRef string) {
	type candidate struct{ index, score, cost int }
	items := make([]candidate, len(o.Elements))
	seen := make(map[string]int)
	for i, el := range o.Elements {
		score := 0
		if el.Ref == actedRef {
			score += 250
		}
		if el.Focused || el.Highlighted {
			score += 100
		}
		if el.Role != "link" {
			score += 2
		}
		if el.Label == "" || el.Disabled {
			score -= 3
		}
		key := el.Role + "\x00" + el.Label
		score -= min(seen[key], 4) * 4
		seen[key]++
		items[i] = candidate{i, score, jsonSize(el) + 1}
	}
	for _, i := range o.InView {
		if i >= 0 && i < len(items) {
			items[i].score += 12
		}
	}
	sort.SliceStable(items, func(i, j int) bool { return items[i].score > items[j].score })
	keep := make([]bool, len(items))
	for _, c := range items {
		if c.cost <= room {
			keep[c.index] = true
			room -= c.cost
		}
	}
	o.shown = []control{}
	for i, el := range o.Elements {
		if keep[i] {
			o.shown = append(o.shown, el)
		} else {
			o.folded = append(o.folded, el)
		}
	}
}

func (o *observation) budgetResult(tab int, since string, previous *observation, extra map[string]any, actedRef string) map[string]any {
	budget := o.view.Budget
	full := o.result(tab, "", nil)
	for k, v := range extra {
		full[k] = v
	}
	full["elements"], full["folded"] = []control{}, len(o.Elements)
	// Keep room for controls. Trim text on rune boundaries after accounting for JSON escaping.
	if o.view.TextChars > 0 {
		full["text"] = ""
	}
	if jsonSize(full) > budget/2 {
		delete(full, "url")
		delete(full, "title")
		full["metadata_truncated"] = true
	}
	if o.view.TextChars > 0 {
		text := []rune(o.Text)
		room := budget*3/4 - jsonSize(full) + 2
		n := sort.Search(len(text)+1, func(i int) bool { return jsonSize(string(text[:i])) > room }) - 1
		full["text"], full["text_truncated"] = string(text[:n]), n < len(text) || o.TextTruncated
	}
	o.fold(budget-jsonSize(full), actedRef)
	full["elements"], full["folded"] = o.shown, len(o.folded)
	if previous == nil || previous.id != since || previous.view != o.view {
		return full
	}
	// A diff can cost more than its replacement when many controls disappear.
	cur, prev := *o, *previous
	cur.Elements, prev.Elements = o.shown, previous.shown
	delta := cur.result(tab, since, &prev)
	for k, v := range extra {
		delta[k] = v
	}
	delta["folded"] = len(o.folded)
	if jsonSize(delta) > budget {
		return full
	}
	return delta
}

func (s *mcpServer) expandSnapshot(tab int, args map[string]any, o *observation) (any, error) {
	if o == nil || o.view.Budget == 0 || optionalStringArg(args, "expand") != o.id {
		return nil, errors.New("expired expansion; observe again")
	}
	for k := range args {
		switch k {
		case "tab_id", "expand", "budget_bytes", "match", "offset":
		default:
			return nil, errors.New("expand cannot change the view or request a diff")
		}
	}
	budget := o.view.Budget
	if _, ok := args["budget_bytes"]; ok {
		n, err := snapshotBudget(args)
		if err != nil {
			return nil, err
		}
		budget = n
	}
	match := ""
	if raw, ok := args["match"]; ok {
		v, ok := raw.(string)
		if !ok || len(v) > 1024 {
			return nil, errors.New("match must be a string up to 1024 bytes")
		}
		match = strings.ToLower(v)
	}
	offset, _, err := optionalIntArg(args, "offset")
	if err != nil || offset < 0 || offset > len(o.folded) {
		return nil, errors.New("invalid expansion offset")
	}
	p := observedTab{id: tab, runner: s.runner}
	if err := p.attach(); err != nil {
		return nil, err
	}
	var valid bool
	if err := p.script(o.contextID, `function(id){const s=globalThis.__freeuseControls;return !!s && s.snapshot===id && s.url===location.href}`, &valid, o.id); err != nil || !valid {
		return nil, errors.New("stale document; observe again")
	}
	out := map[string]any{"snapshot_id": o.id, "tab_id": tab, "elements": []control{}, "next_offset": len(o.folded)}
	room := budget - jsonSize(out)
	delete(out, "next_offset")
	items := []control{}
	for i := offset; i < len(o.folded); i++ {
		el := o.folded[i]
		if match != "" && !strings.Contains(strings.ToLower(el.Role+" "+el.Label), match) {
			continue
		}
		cost := jsonSize(el) + 1
		if cost > room {
			if len(items) == 0 {
				return nil, errors.New("one control exceeds the expansion budget; increase budget_bytes")
			}
			out["next_offset"] = i
			break
		}
		room -= cost
		items = append(items, el)
	}
	out["elements"] = items
	return out, nil
}
