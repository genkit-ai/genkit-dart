// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

const _modelName = 'scriptedModel';

ToolRequestPart _request(String name, {String? ref}) => ToolRequestPart(
  toolRequest: ToolRequest(name: name, ref: ref, input: {}),
);

/// One scripted model call: the chunks it streams, then its final message.
typedef _Turn = ({List<List<Part>> chunks, List<Part> message});

/// The tool requests of [chunk] as `(name, ref)` pairs, in order.
List<(String, String?)> _requestsOf(GenerateResponseChunk chunk) => [
  for (final part in chunk.content)
    if (part.toolRequest case final toolRequest?)
      (toolRequest.name, toolRequest.ref),
];

/// The tool responses of [chunk] as `(name, ref)` pairs, in order.
List<(String, String?)> _responsesOf(GenerateResponseChunk chunk) => [
  for (final part in chunk.content)
    if (part.toolResponsePart?.toolResponse case final toolResponse?)
      (toolResponse.name, toolResponse.ref),
];

void main() {
  group('streaming tool requests the model did not stream', () {
    late Genkit genkit;

    setUp(() {
      genkit = Genkit(isDevEnv: false);
      for (final name in ['toolA', 'toolB']) {
        genkit.defineTool(
          name: name,
          description: 'A test tool',
          inputSchema: .map(.string(), .dynamicSchema()),
          fn: (input, context) async => .response('$name output'),
        );
      }
      genkit.defineTool(
        name: 'pausingTool',
        description: 'A tool that interrupts',
        inputSchema: .map(.string(), .dynamicSchema()),
        fn: (input, context) async => .interrupt('CONFIRM'),
      );
    });

    tearDown(() async {
      await genkit.shutdown();
    });

    /// Defines a model that plays [turns] in order, one per model call. Chunks
    /// are only sent when the caller streams.
    void defineScriptedModel(List<_Turn> turns) {
      var call = 0;
      genkit.defineModel(
        name: _modelName,
        fn: (request, context) async {
          final turn = turns[call++];
          if (context.streamingRequested) {
            for (final content in turn.chunks) {
              context.sendChunk(ModelResponseChunk(content: content));
            }
          }
          return ModelResponse(
            finishReason: .stop,
            message: Message(role: .model, content: turn.message),
          );
        },
      );
    }

    test('a request the model did not stream is sent before its response, '
        'in the model message slot', () async {
      defineScriptedModel([
        (chunks: [], message: [_request('toolA', ref: 'ref1')]),
        (
          chunks: [
            [TextPart(text: 'done')],
          ],
          message: [TextPart(text: 'done')],
        ),
      ]);

      final chunks = <GenerateResponseChunk>[];
      final response = await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA'],
        onChunk: chunks.add,
      );

      expect(response.text, 'done');
      expect(chunks, hasLength(3));

      expect(chunks[0].role, Role.model);
      expect(chunks[0].index, 0);
      expect(chunks[0].content, hasLength(1));
      expect(_requestsOf(chunks[0]), [('toolA', 'ref1')]);
      expect(chunks[0].previousChunks, isEmpty);

      expect(chunks[1].role, Role.tool);
      expect(chunks[1].index, 1);
      expect(_responsesOf(chunks[1]), [('toolA', 'ref1')]);
      expect(chunks[1].previousChunks, hasLength(1));

      expect(chunks[2].role, Role.model);
      expect(chunks[2].index, 2);
      expect(chunks[2].text, 'done');
    });

    test('a request the model streamed is not repeated', () async {
      defineScriptedModel([
        (
          chunks: [
            [_request('toolA', ref: 'ref1')],
          ],
          message: [_request('toolA', ref: 'ref1')],
        ),
        (chunks: [], message: [TextPart(text: 'done')]),
      ]);

      final chunks = <GenerateResponseChunk>[];
      await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA'],
        onChunk: chunks.add,
      );

      expect(chunks, hasLength(2));
      expect(chunks[0].role, Role.model);
      expect(chunks[0].index, 0);
      expect(_requestsOf(chunks[0]), [('toolA', 'ref1')]);
      expect(chunks[1].role, Role.tool);
      expect(chunks[1].index, 1);
      expect(_responsesOf(chunks[1]), [('toolA', 'ref1')]);
    });

    test('a request streamed without the ref its final message has is not '
        'repeated', () async {
      defineScriptedModel([
        (
          chunks: [
            [_request('toolA')],
          ],
          message: [_request('toolA', ref: 'ref1')],
        ),
        (chunks: [], message: [TextPart(text: 'done')]),
      ]);

      final chunks = <GenerateResponseChunk>[];
      await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA'],
        onChunk: chunks.add,
      );

      expect(chunks, hasLength(2));
      expect(chunks[0].role, Role.model);
      expect(_requestsOf(chunks[0]), [('toolA', null)]);
      expect(chunks[1].role, Role.tool);
      expect(chunks[1].index, 1);
      expect(_responsesOf(chunks[1]), [('toolA', 'ref1')]);
    });

    test('only the requests the model did not stream are sent, and text is '
        'not replayed', () async {
      defineScriptedModel([
        (
          chunks: [
            [TextPart(text: 'thinking')],
            [_request('toolA', ref: 'refA')],
          ],
          message: [
            TextPart(text: 'thinking'),
            _request('toolA', ref: 'refA'),
            _request('toolB', ref: 'refB'),
          ],
        ),
        (chunks: [], message: [TextPart(text: 'done')]),
      ]);

      final chunks = <GenerateResponseChunk>[];
      await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA', 'toolB'],
        onChunk: chunks.add,
      );

      expect(chunks, hasLength(4));
      expect(chunks[0].text, 'thinking');
      expect(_requestsOf(chunks[1]), [('toolA', 'refA')]);

      expect(chunks[2].role, Role.model);
      expect(chunks[2].index, 0);
      expect(chunks[2].content, hasLength(1));
      expect(_requestsOf(chunks[2]), [('toolB', 'refB')]);
      expect(chunks[2].text, isEmpty);

      expect(chunks[3].role, Role.tool);
      expect(chunks[3].index, 1);
      expect(_responsesOf(chunks[3]), [('toolA', 'refA'), ('toolB', 'refB')]);
    });

    test('unstreamed requests are sent together, in message order', () async {
      defineScriptedModel([
        (
          chunks: [],
          message: [
            _request('toolB', ref: 'refB'),
            TextPart(text: 'and'),
            _request('toolA', ref: 'refA'),
          ],
        ),
        (chunks: [], message: [TextPart(text: 'done')]),
      ]);

      final chunks = <GenerateResponseChunk>[];
      await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA', 'toolB'],
        onChunk: chunks.add,
      );

      expect(chunks, hasLength(2));
      expect(chunks[0].role, Role.model);
      expect(chunks[0].index, 0);
      expect(chunks[0].content, hasLength(2));
      expect(_requestsOf(chunks[0]), [('toolB', 'refB'), ('toolA', 'refA')]);
      expect(chunks[1].role, Role.tool);
    });

    test('an empty ref counts as no ref', () async {
      defineScriptedModel([
        (
          chunks: [
            [_request('toolA', ref: '')],
          ],
          message: [
            _request('toolA', ref: ''),
            _request('toolB', ref: ''),
          ],
        ),
        (chunks: [], message: [TextPart(text: 'done')]),
      ]);

      final chunks = <GenerateResponseChunk>[];
      await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA', 'toolB'],
        onChunk: chunks.add,
      );

      expect(chunks, hasLength(3));
      expect(_requestsOf(chunks[0]), [('toolA', '')]);
      expect(chunks[1].role, Role.model);
      expect(chunks[1].index, 0);
      expect(_requestsOf(chunks[1]), [('toolB', '')]);
      expect(chunks[2].role, Role.tool);
      expect(chunks[2].index, 1);
    });

    test('a request that interrupts is still sent', () async {
      defineScriptedModel([
        (chunks: [], message: [_request('pausingTool', ref: 'ref1')]),
      ]);

      final chunks = <GenerateResponseChunk>[];
      final response = await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['pausingTool'],
        onChunk: chunks.add,
      );

      expect(response.finishReason, FinishReason.interrupted);
      expect(response.interrupts, hasLength(1));
      expect(chunks, hasLength(1));
      expect(chunks[0].role, Role.model);
      expect(chunks[0].index, 0);
      expect(_requestsOf(chunks[0]), [('pausingTool', 'ref1')]);
    });

    test('a request returned to the caller is still sent', () async {
      defineScriptedModel([
        (chunks: [], message: [_request('toolA', ref: 'ref1')]),
      ]);

      final chunks = <GenerateResponseChunk>[];
      final response = await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA'],
        returnToolRequests: true,
        onChunk: chunks.add,
      );

      expect(response.toolRequests, hasLength(1));
      expect(chunks, hasLength(1));
      expect(chunks[0].role, Role.model);
      expect(chunks[0].index, 0);
      expect(_requestsOf(chunks[0]), [('toolA', 'ref1')]);
    });

    test('what a model streamed in one turn does not count for the '
        'next', () async {
      defineScriptedModel([
        (
          chunks: [
            [_request('toolA')],
          ],
          message: [_request('toolA')],
        ),
        (chunks: [], message: [_request('toolA')]),
        (chunks: [], message: [TextPart(text: 'done')]),
      ]);

      final chunks = <GenerateResponseChunk>[];
      await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA'],
        onChunk: chunks.add,
      );

      expect(
        [for (final c in chunks) (c.role, c.index)],
        [(Role.model, 0), (Role.tool, 1), (Role.model, 2), (Role.tool, 3)],
      );
      expect(_requestsOf(chunks[2]), [('toolA', null)]);
    });

    test('a callback that throws on the request chunk fails the generation '
        'before any tool runs', () async {
      var toolRuns = 0;
      genkit.defineTool(
        name: 'countingTool',
        description: 'Counts its runs',
        inputSchema: .map(.string(), .dynamicSchema()),
        fn: (input, context) async {
          toolRuns++;
          return .response('counted');
        },
      );
      defineScriptedModel([
        (chunks: [], message: [_request('countingTool', ref: 'ref1')]),
      ]);

      final response = await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['countingTool'],
        onChunk: (chunk) => throw StateError('callback failed'),
      );

      expect(response.finishReason, FinishReason.failed);
      expect(response.error?.message, contains('callback failed'));
      expect(toolRuns, 0);
    });

    test('a callback that throws on a later turn keeps the turns that '
        'completed', () async {
      defineScriptedModel([
        (chunks: [], message: [_request('toolA', ref: 'ref1')]),
        (chunks: [], message: [_request('toolA', ref: 'ref2')]),
        (chunks: [], message: [TextPart(text: 'done')]),
      ]);

      var requestChunks = 0;
      final response = await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA'],
        onChunk: (chunk) {
          // Fails on the second turn's tool request chunk only.
          if (chunk.role == Role.model && ++requestChunks == 2) {
            throw StateError('callback failed');
          }
        },
      );

      expect(response.finishReason, FinishReason.failed);
      expect(response.error?.message, contains('callback failed'));
      // The first tool round is kept, the failed turn's message is not.
      expect(
        [for (final m in response.messages) m.role],
        [Role.user, Role.model, Role.tool],
      );
    });

    test('without streaming nothing changes', () async {
      defineScriptedModel([
        (
          chunks: [
            [_request('toolA', ref: 'ref1')],
          ],
          message: [_request('toolA', ref: 'ref1')],
        ),
        (chunks: [], message: [TextPart(text: 'done')]),
      ]);

      final response = await genkit.generate(
        model: modelRef(_modelName),
        prompt: 'go',
        toolNames: ['toolA'],
      );

      expect(response.finishReason, FinishReason.stop);
      expect(response.text, 'done');
      expect(
        [for (final m in response.messages) m.role],
        [Role.user, Role.model, Role.tool, Role.model],
      );
    });
  });
}
