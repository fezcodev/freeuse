package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"time"
)

const mayHaveHappened = "It may have taken effect anyway, so check before you send it again."

// callFailure is a browser call that did not do what was asked, in words for the agent.
type callFailure struct {
	reason   string
	advice   string // whether it may have taken effect, and what to do next
	answered bool   // the browser said so itself; otherwise its answer never came
	tabGone  bool
	cause    error // why no answer came
}

func (failure *callFailure) Error() string {
	text := strings.TrimRight(failure.reason, ".") + "."
	if failure.advice != "" {
		text += " " + failure.advice
	}
	return text
}

func (failure *callFailure) Unwrap() error { return failure.cause }

// dialError means that the request was never sent.
type dialError struct{ error }

func (err dialError) Unwrap() error { return err.error }

func cdpMethodOf(method string, params map[string]any) string {
	if method != "executeCdp" {
		return ""
	}
	cdpMethod, _ := params["method"].(string)
	return cdpMethod
}

// unansweredAdvice is for a call that was sent, and whose outcome nobody knows.
func unansweredAdvice(method string, params map[string]any) string {
	switch method {
	case "ping", "getInfo", "getTabs", "getUserTabs", "getUserHistory", "attach", "getFrames", "waitForFileChooser":
		return ""
	}
	if cdpMethodOf(method, params) == "Page.navigate" {
		return "The page may still load, so check with wait_load or page_info before you navigate again."
	}
	return mayHaveHappened
}

func noAnswerFailure(method string, params map[string]any, timeout time.Duration, cause error) error {
	failure := &callFailure{reason: "the connection to the browser broke before it answered", cause: cause}
	var dial dialError
	switch {
	case errors.As(cause, &dial):
		failure.reason = "the browser is not connected, so nothing was sent"
		failure.advice = "Try again in a few seconds. If that fails too, the browser or its FreeUse extension is not running."
		return failure
	case errors.Is(cause, os.ErrDeadlineExceeded):
		failure.reason = fmt.Sprintf("timed out after %v without an answer from the browser", timeout)
	}
	failure.advice = unansweredAdvice(method, params)
	return failure
}

// answeredFailure returns nil when the browser did what was asked. JavaScript that throws is an
// answer of the page and no failure: the caller finds it in exceptionDetails.
func answeredFailure(method string, params map[string]any, response map[string]any) error {
	if rpcError, _ := response["error"].(map[string]any); rpcError != nil {
		reason, _ := rpcError["message"].(string)
		// The debugger's own errors are JSON inside the message.
		var inner struct{ Message, Data string }
		if json.Unmarshal([]byte(reason), &inner) == nil && inner.Message != "" {
			reason = inner.Message
			if inner.Data != "" {
				reason += ": " + inner.Data
			}
		}
		failure := &callFailure{reason: reason, answered: true}
		switch {
		case strings.Contains(reason, "is not part of browser session"):
			failure.tabGone = true
			failure.advice = "It is closed, or this session did not open or claim it. The tabs tool lists the tabs you can use."
		case strings.HasPrefix(reason, "Timed out after "),
			strings.Contains(reason, "navigated or closed"), // the page went away while the command ran
			strings.Contains(reason, "Detached while handling command"):
			failure.advice = unansweredAdvice(method, params)
		}
		return failure
	}
	if cdpMethodOf(method, params) == "Page.navigate" {
		result, _ := response["result"].(map[string]any)
		// A download also ends the navigation with an error, but it does what was asked.
		if errorText, _ := result["errorText"].(string); errorText != "" && result["isDownload"] != true {
			failure := &callFailure{reason: "the browser did not load the page: " + errorText, answered: true}
			if errorText == "net::ERR_ABORTED" {
				failure.advice = "The tab may still show the page from before."
			}
			return failure
		}
	}
	return nil
}
