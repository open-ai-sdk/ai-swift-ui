# ai-swift-ui

SwiftUI client SDK for AI chat applications using the AI SDK **v7** UI message stream protocol.

## Features

- **Chat session** — `@MainActor @Observable ChatSession` with send, stop, regenerate, resubmit, message editing, and error handling
- **Smooth streaming** — word-level typewriter effect via `smoothStreamDelay`
- **Tool loop** — automatic client-side tool execution with `onToolCall`, `addToolOutput`, `sendAutomaticallyWhen`
- **Tool approval** — `addToolApprovalResponse` for human-in-the-loop tool gating; denial terminates the loop
- **Streaming tool input** — `tool-input-delta` partial-JSON accumulation (tolerant repair, depth/size bounded)
- **Rich parts** — text, reasoning, tool invocations, sources, files, custom, reasoning-files, step boundaries
- **Image collapse** — images are `.file` parts (v7 single file shape); Gemini `thoughtSignature` via `FilePart.thoughtSignature` (stored in `providerMetadata`)
- **Nested usage** — `UIMessage.usage` reads the v7 nested token shape from the `finish` chunk's message metadata
- **Data-part validation** — opt-in `dataPartSchemas` validators (keyed by full chunk type) that hard-halt the stream on an invalid payload
- **Attachments** — `PendingAttachment` staging + `AttachmentUploader` protocol
- **Auth** — `TokenProvider` protocol for async bearer token injection
- **Persistence** — `snapshot()` / `restore(from:)` + Codable message arrays
- **HTTP transport** — configurable `HTTPChatTransport` with headers, `requestBuilder`, `TokenProvider`
- **Protocol-first** — `ChatTransport` protocol lets you swap in any network layer

## v7 UI protocol (breaking changes)

This is a **clean break** to AI SDK v7 UI parity (no deprecated aliases). Major version bump.

Renamed public APIs (update all call sites):

| v6 (removed) | v7 |
|---|---|
| `addToolResult(toolCallId:output:...)` | `addToolOutput(toolCallId:output:...)` |
| `onDataPart` callback | `onData` |
| `UIMessage.usageTokens` / `UsageTokens` | `UIMessage.usage` / `Usage` (nested shape, read from `finish` metadata) |
| `.image(FilePart)` part | `.file(FilePart)` (mediaType `image/*`) |
| `FilePart.name` | `FilePart.filename` |
| `ToolInvocationPart.approvalId` | `ToolInvocationPart.approval: ToolApproval?` |

New on the wire: `trigger` (`submit-message` / `regenerate-message`) + `messageId` on the request envelope; the 7-state tool machine (adds `approval-responded`); `tool-approval-response` / `reasoning-file` / `custom` chunks; `step-start` boundary parts; text/reasoning `state` (`streaming`/`done`).

Persistence migration: persisted v6 messages decode forward — a bare top-level `approvalId` is lifted into `approval`, and a legacy `.image` part discriminator decodes as `.file`.

## Quick Start

```swift
import AISwiftUI

let transport = HTTPChatTransport(
    apiURL: URL(string: "https://api.example.com/chat")!,
    headers: { ["Authorization": "Bearer \(token)"] }
)

let session = ChatSession(id: "conversation-1", transport: transport)
await session.send(.user(text: "Hello!"))

// SwiftUI — session.messages, session.status, session.error are all @Observable
```

### Tool approval + validation

```swift
// Auto-resubmit once every approval in the last step has been responded to.
session.sendAutomaticallyWhen = ChatSession.lastAssistantMessageIsCompleteWithApprovalResponses

// Validate data chunks at runtime; an invalid payload halts the stream.
session.dataPartSchemas = [
    "data-usage": DataPartValidators.usage,
    "data-suggested-questions": DataPartValidators.suggestedQuestions,
]

// Respond to a pending approval (denial does NOT resubmit).
await session.addToolApprovalResponse(approvalId: id, approved: true)
```

## Not yet implemented (out of scope)

- `convertToModelMessages` server-side bridge (client-only SDK).
- `useCompletion` / `useObject` hooks (React-specific).
- Strict-mode chunk validation (fail-on-unknown); permissive decoding retained.
- `DirectChatTransport` (in-process test transport); HTTP mocking suffices.
- `InferUIDataParts` compile-time generics (runtime `dataPartSchemas` validation ships instead).
- Outgoing encoding of tool/reasoning/source/data parts into the request body. **Caveat:**
  `HTTPChatTransport.makeEncodablePart` currently strips `.toolInvocation` / `.reasoning` /
  `.sourceURL` / `.sourceDocument` / `.data` from the outgoing body. This is safe only if the
  server is stateful by `chatId` (unverified). Against a stateless server, multi-turn tool loops
  lose tool-result history. Revisit: encode these parts (+ contract test), or document the
  stateful-server prerequisite and provide a `prepareSendRequest` hook example.

## Package Structure

```
Sources/AISwiftUI/
  Session/      ChatSession, tool-loop, approval, completion-checks, enhancements
  Transport/    ChatTransport, HTTPChatTransport, TokenProvider, TransportTypes
  Stream/       UIMessageChunkDecoder, UIMessageStreamReducer, PartialJSON, SmoothStreamAdapter
  Models/       UIMessage, UIMessagePart, Usage, part types, JSONValue
  Attachments/  PendingAttachment, AttachmentUploader
  Persistence/  MessagePersistence
```

## License

MIT — see [LICENSE](LICENSE) for details.


## Requirements

- Swift 6.0+
- macOS 14+ / iOS 17+

## Installation

```swift
dependencies: [
    .package(url: "https://github.com/gnas-space/ai-sdk-go", from: "0.1.0")
],
targets: [
    .target(name: "YourApp", dependencies: [
        .product(name: "AISwiftUI", package: "ai-sdk-go")
    ])
]
```

## Quick Start

```swift
import AISwiftUI

let transport = HTTPChatTransport(
    apiURL: URL(string: "https://api.example.com/chat")!,
    headers: { ["Authorization": "Bearer \(token)"] }
)

let session = ChatSession(id: "conversation-1", transport: transport)
await session.send(.user(text: "Hello!"))

// SwiftUI — session.messages, session.status, session.error are all @Observable
```

## Package Structure

```
Sources/AISwiftUI/
  Session/      ChatSession, tool-loop, enhancements
  Transport/    ChatTransport, HTTPChatTransport, TokenProvider
  Stream/       UIMessageChunkDecoder, UIMessageStreamReducer, SmoothStreamAdapter
  Models/       UIMessage, UIMessagePart, ChatRole, ChatStatus, JSONValue, part types
  Attachments/  PendingAttachment, AttachmentUploader
  Persistence/  MessagePersistence
```

## License

MIT — see [LICENSE](LICENSE) for details.
