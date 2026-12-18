[![Pub](https://img.shields.io/pub/v/genkit_openai.svg)](https://pub.dev/packages/genkit_openai)

OpenAI plugin for Genkit Dart. Talks the OpenAI Chat Completions API, so it
drives OpenAI's own models and any host that implements the same API — Groq,
Together AI, OpenRouter and friends — by pointing it at a different
[`baseUrl`](#openai-compatible-apis).

[DeepSeek](#deepseek), [xAI](#xai) and [Mistral](#mistral) get first-class
handles of their own, `deepSeek()`, `xAI()` and `mistral()`, which carry the
key, catalog and request differences each host needs rather than leaving them
to you.

> **Building with a coding agent? Install the Genkit Dart skill first.**
>
> ```bash
> npx skills add genkit-ai/skills --skill developing-genkit-dart
> ```
>
> It teaches your agent the current Genkit Dart APIs and common gotchas.
> Source, manual install and skills for other languages:
> [genkit-ai/skills](https://github.com/genkit-ai/skills).

## Installation

```bash
dart pub add genkit genkit_openai
```

## Usage

### Basic Usage

```dart
import 'package:genkit/genkit.dart';
import 'package:genkit_openai/genkit_openai.dart';

void main() async {
  // Initialize Genkit with the OpenAI plugin. The API key is read from the
  // OPENAI_API_KEY environment variable when not passed explicitly.
  final ai = Genkit(plugins: [openAI()]);

  // Generate text
  final response = await ai.generate(
    model: openAI.model('gpt-6-luna'),
    prompt: 'Tell me a joke.',
  );

  print(response.text);
}
```

### API Key

The key is resolved in this order:

1. `apiKeyProvider`, if given
2. `apiKey`, if given
3. the `OPENAI_API_KEY` environment variable

Creating the plugin does no network I/O and does not require a key, so an app
starts up (and the Dev UI connects) offline. A missing or invalid key surfaces
when a model is actually called.

This is deliberately more permissive than the other Genkit SDKs, not parity
with them: the JS plugin throws when constructed without a key and Go panics
in `Init`. Dart defers the requirement to call time so the Dev UI stays
usable before a key is exported, matching `genkit_anthropic`.

Model discovery via `GET /models` happens only when listing actions, and is
best-effort: if it fails, the plugin falls back to a curated catalog of common
models plus any `models:` you registered. Each curated model carries per-model
capability metadata; see [Available Models](#available-models). Models outside
that catalog still work when named explicitly, so newly released ids need no
plugin update.

### With Custom Options

```dart
final response = await ai.generate(
  model: openAI.model('gpt-5.4'),
  prompt: 'Write a haiku about Dart.',
  config: OpenAIChatOptions(
    // gpt-5.4 takes sampling parameters only with reasoning off.
    reasoningEffort: 'none',
    temperature: 0.7,
    maxTokens: 100,
  ),
);
```

### Streaming

```dart
await for (final chunk in ai.generateStream(
  model: openAI.model('gpt-6-luna'),
  prompt: 'Count from 1 to 10.',
)) {
  for (final part in chunk.content) {
    if (part.isText) {
      print(part.text);
    }
  }
}
```

### Tool Calling

```dart
import 'dart:io';
import 'package:genkit/genkit.dart';
import 'package:genkit_openai/genkit_openai.dart';
import 'package:schemantic/schemantic.dart';

part 'example.g.dart';

@Schema()
abstract class $WeatherInputSchema {
  String get location;
}

@Schema()
abstract class $WeatherOutputSchema {
  int get temperature;
  String get condition;
}

void main() async {
  final ai = Genkit(plugins: [
    openAI(apiKey: Platform.environment['OPENAI_API_KEY']),
  ]);

  ai.defineTool(
    name: 'getWeather',
    description: 'Get the weather for a location',
    inputSchema: WeatherInputSchema.$schema,
    outputSchema: WeatherOutputSchema.$schema,
    fn: (input, ctx) async {
      return .response(WeatherOutput(
        temperature: 72,
        condition: 'sunny',
      ));
    },
  );

  final response = await ai.generate(
    model: openAI.model('gpt-5.5'),
    prompt: 'What\'s the weather in Boston?',
    toolNames: ['getWeather'],
  );

  print(response.text);
}
```

### Multi-turn Conversations

```dart
final response = await ai.generate(
  model: openAI.model('gpt-6-luna'),
  messages: [
    Message(
      role: Role.user,
      content: [TextPart(text: 'My name is Alice.')],
    ),
    Message(
      role: Role.model,
      content: [TextPart(text: 'Hello Alice! Nice to meet you.')],
    ),
    Message(
      role: Role.user,
      content: [TextPart(text: 'What is my name?')],
    ),
  ],
);
```

## OpenAI-Compatible APIs

Point the plugin at any OpenAI-compatible host with `baseUrl`. Use `name` to
give each backend a unique identity — this is required when registering
multiple backends in the same `Genkit` instance, and it becomes the namespace
prefix for that backend's models.

Two things to know before pointing this at a non-OpenAI host:

- **Model discovery is optional.** `GET /models` is only called when listing
  actions, and a host that does not serve it degrades to a warning. Name any
  model explicitly and it resolves whether or not the host advertises it — but
  what the Dev UI *lists* for a custom `baseUrl` is only what discovery
  returned plus your `models:`. The curated OpenAI catalog is deliberately
  withheld, so a Groq backend does not offer you `groq/gpt-4o`. Declare the
  models you care about in `models:` to see them listed.
- **Streaming always sends `stream_options.include_usage`.** Hosts that reject
  unknown stream options will refuse streaming calls.

Compatibility is verified against a local fake host
(`test/openai_plugin_compat_test.dart`) covering `baseUrl` routing, auth,
custom headers, custom models, streaming and error mapping — not against each
provider's live API, so treat the providers named above as examples of the
shape rather than a certified list.

### Groq

```dart
final ai = Genkit(plugins: [
  openAI(
    name: 'groq',
    apiKey: Platform.environment['GROQ_API_KEY'],
    baseUrl: 'https://api.groq.com/openai/v1',
    models: [
      CustomModelDefinition(
        name: 'llama-3.3-70b-versatile',
        info: ModelInfo(
          label: 'Llama 3.3 70B',
          supports: {
            'multiturn': true,
            'tools': true,
            'systemRole': true,
          },
        ),
      ),
    ],
  ),
]);

final response = await ai.generate(
  model: openAI.model('llama-3.3-70b-versatile', namespace: 'groq'),
  prompt: 'Hello!',
);
```

To describe a model that serves a known one under another name, start from the
curated entry with `modelInfoFor` (or `xaiModelInfoFor` /
`deepSeekModelInfoFor` / `mistralModelInfoFor`):

```dart
CustomModelDefinition(
  name: 'my-gpt-proxy',
  info: modelInfoFor('gpt-5.5'),
)
```

The curated entries follow the providers' model lists, so what these return can
change between releases.

### Multiple Backends

You can use several OpenAI-compatible providers side by side by giving each a
unique `name`:

```dart
final ai = Genkit(plugins: [
  openAI(apiKey: Platform.environment['OPENAI_API_KEY']),
  openAI(
    name: 'openrouter',
    apiKey: Platform.environment['OPENROUTER_API_KEY'],
    baseUrl: 'https://openrouter.ai/api/v1',
    models: [CustomModelDefinition(name: 'gpt-5.4-mini')],
  ),
]);

// Uses the default OpenAI backend
final a = await ai.generate(
  model: openAI.model('gpt-6-luna'),
  prompt: 'Hello from OpenAI!',
);

// Uses the OpenRouter backend
final b = await ai.generate(
  model: openAI.model('gpt-5.4-mini', namespace: 'openrouter'),
  prompt: 'Hello from OpenRouter!',
);
```

## Available Models

The plugin curates capability metadata (vision, tool calling, structured
outputs, system vs. developer role, lifecycle stage) for the well-known OpenAI
chat models. Reference a model by name:

```dart
final response = await ai.generate(
  model: openAI.model('gpt-5.5'),
  prompt: 'Hello',
);
```

Listing falls back to this catalog when discovery is unavailable. A model
with an announced shutdown date is still listed, with the `deprecated` stage,
and leaves the catalog in a plugin release after OpenAI shuts it down. A
removed model still resolves by name, with the generic defaults, and OpenAI
answers for it with a 404. Models only the Responses API serves, such as
`gpt-5.5-pro` and `gpt-5.3-codex`, are listed and use the Responses API by
default. Other `-pro` and Responses-only models that `GET /models` reports are
left out of the listing, as are realtime, live and audio-chat models and
legacy completion models.
`gpt-5-search-api` is listed as a chat model without tools.
The catalog itself is internal and changes with OpenAI's model list in any
release.

`gpt-5.4`, `gpt-5.4-mini`, `gpt-5.4-nano`, `gpt-5.5`, `gpt-5.6-sol`,
`gpt-5.6-terra`, `gpt-5.6-luna`, `gpt-6-sol`, `gpt-6-luna` and `gpt-6.1-terra`
advertise tools, but take function tools on Chat Completions only with
`reasoningEffort: 'none'`. That effort is the default for `gpt-5.4`,
`gpt-5.4-mini`, `gpt-5.4-nano` and `gpt-5.5`; set it yourself for the others.
The plugin does not check the effort for you.
`gpt-6-astra`, `gpt-6.1-sol` and their `-healthcare` variants take tools only
on the Responses API. They advertise tools; a request with tools on Chat
Completions fails with `INVALID_ARGUMENT`, so use `openAI.responsesModel()` for
it.

The catalog is not the set of usable models. Any OpenAI-compatible model works
by passing its name to `model()`; a name that is not curated takes the current
multimodal defaults (on OpenAI's own host, an o-series name is described as a
reasoning model), and a dated snapshot resolves to the capabilities of the
alias it belongs to:

```dart
final response = await ai.generate(
  // Resolves to the curated gpt-5.5 capabilities.
  model: openAI.model('gpt-5.5-2026-04-23'),
  prompt: 'Hello',
);
```

To correct or extend what the plugin knows about a model — most often for a
model released after this version of the plugin, or one served by a proxy that
supports less than OpenAI does — pass a `CustomModelDefinition` with explicit
`info`.

Behind a custom `baseUrl`, a curated model keeps its capabilities: a gateway
serving `gpt-5-search-api` is serving that model. A model OpenAI has shut down
is no longer curated, so it takes the generic defaults there too. OpenAI's
deployment details do not carry over, since the label, lifecycle stage and
snapshot list all describe OpenAI's own hosting. The catalog is also not added
to that host's listing: what a compatible provider lists is whatever its
`/models` reports plus the models you register.

### Text to Speech

Speech models are referenced with `speechModel()` rather than `model()`, take
`OpenAISpeechOptions`, and answer with a single audio media part whose `url` is
a base64 `data:` URL:

```dart
final response = await ai.generate(
  model: openAI.speechModel('gpt-4o-mini-tts'),
  prompt: 'Genkit is an amazing AI framework.',
  config: OpenAISpeechOptions(
    voice: 'sage',
    instructions: 'Speak in a calm, warm tone.',
  ),
);

final media = response.media!;            // contentType: audio/mpeg
final bytes = base64Decode(media.url.split(',').last);
await File('speech.mp3').writeAsBytes(bytes);
```

All three accept `speed` (0.25-4.0). `instructions` is honored only by
`gpt-4o-mini-tts`; the older two ignore it.

Speech models are detected by name (`*tts*`). For an OpenAI-compatible provider
whose speech model is named differently, declare media output when registering
it and the plugin will route it to `/audio/speech`:

```dart
openAI(
  name: 'voicecorp',
  baseUrl: 'https://api.voicecorp.example/v1',
  models: [
    CustomModelDefinition(
      name: 'voicebox-1',
      info: ModelInfo(supports: {'output': ['media']}),
    ),
  ],
)
```

### Speech to Text

Transcription models take audio in and return text. The audio goes in through
`promptParts` as a `MediaPart` holding a base64 `data:` URL:

```dart
final response = await ai.generate(
  model: openAI.transcriptionModel('whisper-1'),
  promptParts: [
    MediaPart(
      media: Media(contentType: 'audio/mpeg', url: 'data:audio/mpeg;base64,...'),
    ),
  ],
  config: OpenAITranscriptionOptions(language: 'en'),
);

print(response.text); // 'The quick brown fox jumps over the lazy dog.'
```

`whisper-1`, `gpt-4o-transcribe` and `gpt-4o-mini-transcribe` are supported.
Set `responseFormat: 'srt'` or `'vtt'` to get subtitle markup instead of a
plain transcript, and `'verbose_json'` (with `timestampGranularities`) for
timing metadata. `response.text` is the transcript either way; the decoded
response — segments, timestamps, logprobs — is on `response.raw`. Ask for
`outputFormat: 'json'` and the JSON object comes through whole instead, so
`response.output` parses.

`whisper-1` can also translate: `translate: true` routes the request to
OpenAI's translation endpoint, which returns English text for audio in any
language.

```dart
final response = await ai.generate(
  model: openAI.transcriptionModel('whisper-1'),
  promptParts: [MediaPart(media: spanishAudio)],
  config: OpenAITranscriptionOptions(translate: true),
);
```

A compatible provider whose transcription model is not named `*whisper*` or
`*transcribe*` names the API it is served by:

```dart
CustomModelDefinition(
  name: 'earbox-1',
  kind: OpenAIModelKind.transcription,
)
```

`kind` and not `info`: `supports: {'media': true}` describes a vision chat
model just as well as a transcription one, so it cannot be the signal. Speech
models are the exception — `output: ['media']` says the model returns audio and
nothing else — and are still recognised from `info` as well as by name.

## Embeddings

Embedders resolve the same way models do:

```dart
final vectors = await ai.embed(
  embedder: openAI.embedder('text-embedding-3-small'),
  document: DocumentData(content: [TextPart(text: 'The cat sat on the mat.')]),
);

print(vectors.single.embedding.length); // 1536
```

Passing `documents:` instead takes a list and returns one vector per document, in
order. A corpus larger than the 2048 inputs OpenAI accepts per request is split
across requests rather than rejected.

Each document's text parts are joined with newlines; media parts are dropped,
since OpenAI has no multimodal embedder. A document carrying no text at all is
rejected before the request goes out.

The curated embedders are described with the vector length each model
returns. The `text-embedding-3-*` models will also return a shorter vector on
request:

```dart
final vectors = await ai.embed(
  embedder: openAI.embedder('text-embedding-3-small'),
  document: DocumentData(content: [TextPart(text: 'hello')]),
  options: OpenAIEmbedderOptions(dimensions: 256),
);
```

As with models, the catalog is not the set of usable embedders: any name works
by passing it to `openAI.embedder()`, it is just described without a vector
length, and behind a custom `baseUrl` only what that host's `/models` reports
is listed.

## DeepSeek

DeepSeek speaks the same API, so it is the same plugin pointed at a different
host and told whose dialect it is speaking:

```dart
final ai = Genkit(plugins: [deepSeek()]);

final response = await ai.generate(
  model: deepSeek.model('deepseek-flash'),
  prompt: 'Hello!',
);
```

The key comes from `DEEPSEEK_API_KEY` when it is not passed explicitly.
The plugin curates `deepseek-flash` (1M context, image input, thinking on by
default) and `deepseek-v4-pro` (text only).
`deepseek-chat` and `deepseek-reasoner` are curated as `deprecated`. DeepSeek
announced their discontinuation for 2026-07-24 but still serves both, routing
them to the non-thinking and thinking modes of Flash, so they stay listed,
with honest capabilities, until the names stop answering.

No entry claims whether a model thinks. On DeepSeek that is a request-time
mode rather than a property of the name: `deepseek-chat` is Flash with
thinking off by default, and it still honours a `reasoningEffort` that asks
for it. Nothing is refused locally on that basis.

Three things differ on the wire, and the plugin handles each:

- The token limit goes out as `max_tokens`. DeepSeek ignores
  `max_completion_tokens` silently rather than rejecting it, so a limit sent
  under OpenAI's newer name would simply be lost.
- Structured output asks for `json_object`. DeepSeek has no `json_schema`, so
  the plugin writes the schema into the prompt instead, and makes sure the
  prompt says "json", which DeepSeek requires.
- When a request carries tools, previous turns' reasoning is replayed as
  `reasoning_content`. DeepSeek concatenates it into the context and loses the
  thread otherwise. Without tools it is not sent, because DeepSeek ignores it
  and OpenAI never asked for it.

`reasoningEffort` works as it does for OpenAI. DeepSeek's own settings are
`none`, `low`, `high` and `max`, and it maps the rest onto them — `minimal`
runs as `low`, `medium` and `xhigh` as `high` — so every level the option
advertises is sendable and none is refused locally. The effort goes out at the
top level where every host reads it, and alongside it a `thinking` object says
which mode it applies to; `none` means "don't think at all", which is
`thinking: {type: disabled}`.

Two caveats the plugin does not paper over: while thinking, DeepSeek ignores
`temperature`, `presencePenalty` and `frequencyPenalty`, and floors `topP` at
0.95. And thinking is on by default for the models that support it, which is the
opposite of OpenAI's behaviour.

## xAI

Grok speaks the same API, and of the curated providers it is the closest to
OpenAI — same request fields, same `json_schema` structured outputs:

```dart
final ai = Genkit(plugins: [xAI()]);

final response = await ai.generate(
  model: xAI.model('grok-4.6'),
  prompt: 'Hello!',
);
```

The key comes from `XAI_API_KEY`. The plugin curates the Grok 4.x line plus
`grok-build-0.1`, the coding model. Every Grok text model takes image input,
calls tools and accepts a schema, so they share one capability preset; the only
axis they differ on is whether they reason, and `grok-4.20-0309-non-reasoning`
is the one that does not.

One difference worth knowing: xAI's reasoning levels are `none`, `low`,
`medium`, `high` and `xhigh` — no `minimal` or `max` — and xAI documents the
accepted set as varying per model (4.3 takes `none` and defaults to `low`, 4.6
does neither). The plugin checks the union and leaves the model-level pairing
to the API.

The image and video models (`grok-imagine-*`) are not listed: this plugin
serves chat generation.

## Mistral

Mistral speaks the same API, with a stricter request schema: a field it does
not define is rejected with a 422 validation error rather than ignored.

```dart
final ai = Genkit(plugins: [mistral()]);

final response = await ai.generate(
  model: mistral.model('mistral-small-latest'),
  prompt: 'Hello!',
);
```

The key comes from `MISTRAL_API_KEY`. The plugin curates the `-latest`
aliases of Mistral Large (Large 4), Mistral Small and Ministral 14B, 8B and 3B
(image input, tools, JSON schema) and Codestral (text only), plus the
`mistral-embed` (1024 dimensions) and `codestral-embed` (1536 dimensions)
embedders. `mistral-medium-latest` points at Medium 3.5, which Mistral has
deprecated; it is listed with the `deprecated` stage until it retires. Any other name resolves
too, described as text-only chat with neither tools nor JSON output claimed,
since Mistral lists those per model.

`baseUrl` can name any of Mistral's hosts: `api.mistral.ai`,
`api.eu.mistral.ai`, `api.us.mistral.ai` and `codestral.mistral.ai` all get the
catalog and checks above. Any other host is treated as a gateway.

These differ on the wire, and the plugin handles each:

- The token limit goes out as `max_tokens`. Mistral has no
  `max_completion_tokens`.
- `seed` goes out as `random_seed`.
- `user` and `verbosity` are dropped. Mistral has neither field.
- `stream_options` is dropped from streaming requests. The plugin asks every
  other host for usage that way, and Mistral reports usage on the last chunk
  without being asked.
- The embedder `dimensions` option goes out as `output_dimension`, and the
  embedder `user` option is dropped.
- A reply cut off at the model's context length (`model_length`) finishes with
  `FinishReason.length`.

Tools, `toolChoice`, JSON schema structured output and image input go out
unchanged. Other media is refused before the request goes out: inline data
such as a PDF data URI, because the plugin would send it as OpenAI's `file`
part and Mistral's `file` part takes only the id of an uploaded file; and a URL
whose `contentType` is not an image, because it would go out as `image_url`.

Discovery lists what Mistral's `/v1/models` says serves chat completions
(`capabilities.completion_chat`), plus the embedders. The OCR, moderation,
transcription and text-to-speech models are left out; this plugin calls none
of their endpoints. A listed model the catalog does not know takes tool calling
and image input from the entry's `function_calling` and `vision` capabilities,
with text output only.

Those capabilities are read during discovery, so they apply only once
`list()` has run (as the Dev UI does). `resolve()` is synchronous and builds a
model's metadata up front, so a model the catalog does not know that is used
directly, without discovery, reports tool calling and image input as
unsupported. Nothing fails on that: the plugin does not enforce `supports`, and
the request goes out regardless.

A model that thinks - Large 4 always, Small 4 and Medium 3.5 when given a
`reasoningEffort` of `high` - answers with `thinking` chunks ahead of its
text. Each chunk comes back as its own `ReasoningPart`, streamed as it arrives,
with `reasoningSource: 'mistral'` in its metadata and Mistral's signature, when
it sends one, under `thoughtSignature`. In the final message of a stream, the
fragments are joined back into one part per thinking chunk: a fragment that
carries a signature ends its chunk, so each part keeps its own signature. On
later turns those parts go back to
Mistral as `thinking` chunks ahead of the assistant's text, as Mistral asks, so
a tool loop keeps its reasoning. Reasoning from other models in the history
is not sent.

`reasoningEffort` goes out for Large, Small and Medium, and for any name the
catalog does not know. On Mistral's own hosts it is checked before the request
goes out: Large takes `low`, `medium` and `high`; Small and Medium take `none`
and `high`; Ministral and Codestral take none. A model declared through
`models:` with a `CustomModelDefinition` skips that check, so the effort is
sent and the API decides.

## Responses API

The `openAI()` plugin speaks two OpenAI APIs: Chat Completions
(`POST /chat/completions`) and Responses (`POST /responses`). Each chat model
request picks one with the `transport` setting, in this order:

1. `transport` in the request config: `'chat_completions'` or `'responses'`.
2. The plugin option: `openAI(transport: OpenAITransport.responses)`.
3. The model. On OpenAI's own host, a model only the Responses API serves
   (`gpt-5.5-pro`, `gpt-5.3-codex` and the other curated `-pro` and codex
   models) uses Responses. Every other request uses Chat Completions. Behind
   a custom `baseUrl` the default is always Chat Completions, and an explicit
   `'responses'` still works.

`deepSeek()`, `xAI()` and `mistral()` serve Chat Completions only, and refuse
`'responses'` with `INVALID_ARGUMENT`.

```dart
// A Responses-only model needs nothing extra.
await ai.generate(model: openAI.model('gpt-5.5-pro'), prompt: 'Hello');

// Any model, pinned to the Responses API.
await ai.generate(
  model: openAI.responsesModel('gpt-6-luna'),
  prompt: 'Hello',
  config: OpenAIResponsesOptions(
    reasoningEffort: 'low',
    reasoningSummary: 'auto',
  ),
);
```

`openAI.responsesModel()` is the same model action as `openAI.model()`. Its
config type, `OpenAIResponsesOptions`, sets `transport: 'responses'` unless
you set another value.

Streaming, Genkit tools, `toolChoice`, structured output and media input work
on both APIs. On Responses:

- **No server state by default.** Requests send `store: false` and the full
  history. Each part of a model reply keeps the output item it came from at
  `metadata.openai.item`, without its text, and the next request rebuilds the
  item from that and the part's current content. Reasoning therefore carries
  over between turns, and an edited part is sent as edited. Keep part metadata
  when you persist a history.
- **`previousResponseId`** continues from a stored response instead, and
  `store` defaults to `true`. Each model message holds its response id at
  `metadata.openai.responseId`, and the id its response was chained onto at
  `metadata.openai.previousResponseId`. When the history holds the model
  message with that id, the chain point is the newest stored model message
  (`metadata.openai.stored: true`) after it, else that message, so a tool
  loop continues from its newest turn; only the messages after the chain
  point are sent. When it holds only model messages chained onto that id, as
  a tool loop from a prompt does, the chain point is the newest stored
  model message at or after the newest of them. Otherwise the request chains
  onto `previousResponseId` and sends the whole history. With `store: false`
  the request still chains, but OpenAI does not keep the new response: later
  requests send its messages again, and chain onto it only when
  `previousResponseId` names it.
- **`store: true`** without `previousResponseId` continues from the newest
  stored model message in the history, and sends only the leading system
  messages and the messages after it. With no such message it sends the whole
  history. OpenAI uses its own copy of the earlier turns, so editing or
  removing messages before that one, or editing that one, has no effect,
  except for leading system messages. The request fails if OpenAI no longer
  has the response, or if it belongs to another project.
- **Built-in tools** go in `tools`, as OpenAI's own tool objects, sent
  unchanged:

  ```dart
  config: OpenAIResponsesOptions(tools: [{'type': 'web_search'}]),
  ```

  Their calls come back as `custom` parts (`{'openai': {'type':
  'web_search_call'}}`), which are not text and are sent back on the next
  turn. A generated image comes back as a media part. Declare function tools
  as Genkit tools: a `function` entry in `tools` is refused. So is an entry
  with `'execution': 'client'`, such as a `tool_search` your app would run.
- **Use `store: true` for multi-turn image work.** A generated image is sent
  back on the next turn only from a stored response (`metadata.openai.stored`
  on the model message); otherwise it is left out with a warning. A request
  that chains onto that response does not send it: OpenAI already has it.
- **Citations** are on the text part at `metadata.openai.annotations`.
- **Refusals** finish with `FinishReason.blocked` and the refusal text in
  `finishMessage`.
- `stop`, `presencePenalty`, `frequencyPenalty` and `seed` are Chat
  Completions settings and are not sent. `store`, `strict` and `timeout` are
  Responses settings; a Chat Completions request ignores them with a warning.
  It refuses `previousResponseId`, `reasoningSummary` and a non-empty `tools`
  with `INVALID_ARGUMENT`.
- **Images and files from a tool** (`.response(output, parts: [...])`) go to
  the model in one user item after the tool outputs. The tool output stays
  text: `output`, then text, data and resource URIs from the parts, then a
  line that says how many media parts follow. Images and base64 PDFs are sent
  as media. Base64 `text/*` data URLs are decoded into the output. The rest is
  replaced by a note in the output, with a warning: audio, video, remote
  files, base64 files other than images, PDFs and text (for example JSON, zip,
  docx or `application/octet-stream`), `text/*` data URLs that are not base64,
  and text that is not valid base64.
  On Chat Completions, only `output` is sent.
- System messages take text only. Any other part is refused with
  `INVALID_ARGUMENT`.
- An output item that needs an action from your code (`computer_call`,
  `shell_call`, a `tool_search_call` with `execution: 'client'` and similar)
  fails the request with `UNIMPLEMENTED`.

## Reasoning

The o-series and the GPT-5 family take a `reasoningEffort`, which trades latency
and tokens against answer quality:

```dart
final response = await ai.generate(
  model: openAI.model('gpt-5.5'),
  prompt: 'Prove it.',
  config: OpenAIChatOptions(reasoningEffort: 'high'),
);
```

Which of these levels a model accepts moves with the generation — `minimal`
arrived with GPT-5, `none` replaced it in GPT-5.1, `xhigh` came later — so
every level is offered to every reasoning model and OpenAI decides whether the
pair makes sense. The set of levels itself is fixed by `openai_dart`, which
models the parameter as an enum: a level OpenAI ships after this release needs
an SDK bump to reach. What the plugin does check is the model:
sending an effort to one that does not reason is rejected before the request
goes out, naming the model rather than the parameter. Behind a `baseUrl` on
another host that check is skipped, since the catalog describes OpenAI's models
and not that host's, and a model you registered through `models:` is left to
the API to judge - declaring it says more about what it accepts than the
catalog does.

`verbosity` is a separate GPT-5-family knob, controlling how much the model says
rather than how hard it thinks.

When a model returns its chain of thought, it arrives as a `ReasoningPart`
ahead of the answer, and streams as it is produced:

```dart
await for (final chunk in ai.generateStream(model: ..., prompt: ...)) {
  for (final part in chunk.content) {
    if (part.isReasoning) stdout.write(part.reasoning);
  }
}
```

OpenAI's own models never return reasoning on the chat API — they bill it as
reasoning tokens and keep it — so in practice this is a compatible-backend
path: DeepSeek R1 and vLLM send `reasoning_content`, OpenRouter sends
`reasoning`, and both are read.

## Options

The `OpenAIChatOptions` class supports the following options:

- `temperature` (double?, 0.0-2.0) - Sampling temperature
- `topP` (double?, 0.0-1.0) - Nucleus sampling
- `maxTokens` (int?) - Maximum tokens to generate
- `stop` (List<String>?) - Stop sequences
- `presencePenalty` (double?, -2.0 to 2.0) - Presence penalty
- `frequencyPenalty` (double?, -2.0 to 2.0) - Frequency penalty
- `seed` (int?) - Seed for deterministic sampling
- `user` (String?) - User identifier for abuse detection
- `jsonMode` (bool?) - Forces `{"type": "json_object"}`. Only consulted when Genkit's own output config says nothing about the format; any explicit `outputFormat` wins, `'text'` included. See [JSON output](#json-output)
- `visualDetailLevel` (String?, 'auto'|'low'|'high') - Visual detail level for images
- `version` (String?) - Model version override
- `reasoningEffort` (String?, 'none'|'minimal'|'low'|'medium'|'high'|'xhigh'|'max') -
  How hard a reasoning model thinks before answering
- `verbosity` (String?, 'low'|'medium'|'high') - How much the model says in its answer
- `transport` (String?, 'chat_completions'|'responses') - Which API serves the
  request. See [Responses API](#responses-api)

`OpenAIResponsesOptions` has the same options except `stop`,
`presencePenalty`, `frequencyPenalty` and `seed`, and adds:

- `store` (bool?) - Whether OpenAI keeps the response. Defaults to `false`, or
  `true` with `previousResponseId`. `true` also continues from the newest
  stored response in the history
- `previousResponseId` (String?) - Continues from a stored response
- `reasoningSummary` (String?, 'auto'|'concise'|'detailed') - Asks for a
  summary of the model's reasoning, returned as `ReasoningPart`s
- `strict` (bool?) - Enforces the output schema exactly. Defaults to `false`,
  as on Chat Completions
- `tools` (List<Map<String, dynamic>>?) - OpenAI built-in tools
- `timeout` (int?) - Request timeout in milliseconds. Defaults to 10 minutes

The `OpenAISpeechOptions` class supports the following options:

- `voice` (String?) - Voice name, e.g. `'alloy'`, `'sage'`, `'coral'` (defaults to `'alloy'`). Free-form, so new OpenAI voices work without a plugin update
- `instructions` (String?) - Tone and delivery guidance (`gpt-4o-mini-tts` only)
- `speed` (double?, 0.25-4.0) - Playback speed
- `responseFormat` (String?, 'mp3'|'opus'|'aac'|'flac'|'wav'|'pcm') - Audio container (defaults to `'mp3'`)
- `version` (String?) - Model version override

The `OpenAITranscriptionOptions` class supports the following options:

- `language` (String?) - ISO-639-1 code of the spoken language; improves accuracy and latency
- `prompt` (String?) - Decoding hint (vocabulary, names, style). Defaults to the request's text content
- `temperature` (double?, 0.0-1.0) - Sampling temperature
- `responseFormat` (String?, 'json'|'text'|'srt'|'verbose_json'|'vtt') - Transcript format (defaults to `'json'`)
- `timestampGranularities` (List<String>?) - `'word'` and/or `'segment'`; needs `verbose_json`, `whisper-1` only
- `chunkingStrategy` (Object?) - `'auto'` or a server-VAD map; `gpt-4o-transcribe` family only
- `include` (List<String>?) - Extra response fields, e.g. `['logprobs']`
- `translate` (bool?) - Translate to English instead of transcribing; `whisper-1` only
- `version` (String?) - Model version override

The `OpenAIEmbedderOptions` class supports:

- `dimensions` (int?, >= 1) - Length of the returned vector, for the models
  that accept a shorter one
- `user` (String?) - User identifier for abuse detection

### JSON output

There are three ways to get JSON back, in order of preference:

```dart
// 1. A schema - the model is constrained to the shape and `output` is typed.
final response = await ai.generate(
  model: openAI.model('gpt-6-luna'),
  prompt: 'Describe a book.',
  outputSchema: Book.$schema,
);
print(response.output!.title);

// 2. JSON with no particular shape.
final response = await ai.generate(
  model: openAI.model('gpt-6-luna'),
  prompt: 'Return a JSON object with keys "name" and "age".',
  outputFormat: 'json',
);

// 3. The provider flag directly, for callers not using Genkit's output config.
final response = await ai.generate(
  model: openAI.model('gpt-6-luna'),
  prompt: 'Reply with a JSON object.',
  config: OpenAIChatOptions(jsonMode: true),
);
```

`outputSchema` sends `response_format: {"type": "json_schema"}`; the other two
send `{"type": "json_object"}`. Output config wins when both are set, so
`jsonMode` never overrides a schema.

OpenAI rejects `json_object` unless the conversation also asks for JSON, so
options 2 and 3 need the prompt to say so. Option 1 does not.

The plugin sends `strict: false`. Schemas are flattened (`$ref`/`$defs`
resolved); a recursive schema, which cannot be flattened, keeps its `$ref`s and
`$defs`, with its root definition moved to the root. Schemas are otherwise
unmodified, with one exception: OpenAI only accepts a
schema whose root is an object, so for `openAI()` a list, enum or scalar
schema is sent as the `value` property of an object, and the reply is
unwrapped before Genkit parses it. `output` and the streamed text are the
caller's value either way. Strict mode is off because it requires
every property to appear in `required` and `additionalProperties: false` on
every object — which rejects ordinary schemas that have optional fields.

## Custom Headers

You can pass custom headers to the OpenAI client:

```dart
final ai = Genkit(plugins: [
  openAI(
    apiKey: 'your-key',
    headers: {
      'X-Custom-Header': 'value',
    },
  ),
]);
```

## License

Apache 2.0
