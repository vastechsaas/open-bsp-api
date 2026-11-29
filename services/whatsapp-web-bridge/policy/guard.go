// Build-time policy adapter for the pinned external dependency. No WhatsApp
// protocol code is vendored or reimplemented here.
package main

import (
	"os"
	"strings"
)

func main() {
	const path = "/upstream/events.go"
	const anchor = "func (m *Manager) handleMessage(session *Session, evt *events.Message) {"
	const marker = "// OpenBSP staging policy: direct chats only, before any media download."
	content, err := os.ReadFile(path)
	if err != nil {
		panic("external bridge source unavailable")
	}
	source := string(content)
	if strings.Count(source, anchor) != 1 || strings.Contains(source, marker) {
		panic("external bridge policy anchor changed; review upstream")
	}
	guard := "\n\t" + marker + "\n\tif evt.Info.Chat.Server != types.DefaultUserServer && evt.Info.Chat.Server != types.HiddenUserServer { return }\n"
	if err := os.WriteFile(path, []byte(strings.Replace(source, anchor, anchor+guard, 1)), 0644); err != nil {
		panic("cannot apply direct-chat policy")
	}
}
