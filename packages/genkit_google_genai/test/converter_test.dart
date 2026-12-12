// Copyright 2025 Google LLC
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

import 'dart:convert';
import 'package:genkit/genkit.dart';
import 'package:genkit_google_genai/src/common_plugin.dart';
import 'package:genkit_google_genai/src/generated/generativelanguage.dart'
    as gcl;
import 'package:test/test.dart';

void main() {
  group('toGeminiPart', () {
    test('unsupported part errors omit payload and metadata values', () {
      final part = Part.fromJson({
        'data': {'ssn': 'private-unsupported-part-payload'},
        'metadata': {'note': 'private-unsupported-part-metadata'},
      });

      expect(
        () => toGeminiPart(part),
        throwsA(
          isA<GenkitException>()
              .having((e) => e.status, 'status', StatusCode.invalidArgument)
              .having((e) => e.message, 'kind', contains('Part type data'))
              .having(
                (e) => e.toString(),
                'payload absent',
                isNot(contains('private-unsupported-part-payload')),
              )
              .having(
                (e) => e.toString(),
                'metadata absent',
                isNot(contains('private-unsupported-part-metadata')),
              ),
        ),
      );
    });

    test('converts text part', () {
      final part = TextPart(text: 'hello');
      final geminiPart = toGeminiPart(part);
      expect(geminiPart.text, 'hello');
    });

    test('converts media part with data URI', () {
      final data = 'SGVsbG8='; // "Hello" in base64
      final part = MediaPart(
        media: Media(
          url: 'data:text/plain;base64,$data',
          contentType: 'text/plain',
        ),
      );
      final geminiPart = toGeminiPart(part);
      expect(geminiPart.inlineData, isNotNull);
      expect(geminiPart.inlineData!.mimeType, 'text/plain');
      // Verify data is bytes
      expect(utf8.decode(base64Decode(geminiPart.inlineData!.data!)), 'Hello');
    });

    test('converts media part with data URI and no explicit contentType', () {
      final data = 'SGVsbG8=';
      final part = MediaPart(media: Media(url: 'data:text/plain;base64,$data'));
      final geminiPart = toGeminiPart(part);
      expect(geminiPart.inlineData, isNotNull);
      expect(geminiPart.inlineData!.mimeType, 'text/plain');
    });

    test('converts http/s media URL to FileData', () {
      final part = MediaPart(
        media: Media(
          url: 'https://example.com/image.png',
          contentType: 'image/png',
        ),
      );
      final geminiPart = toGeminiPart(part);
      expect(geminiPart.fileData, isNotNull);
      expect(geminiPart.fileData!.mimeType, 'image/png');
      expect(geminiPart.fileData!.fileUri, 'https://example.com/image.png');
    });

    test(
      'converts http/s media URL to FileData with no explicit contentType',
      () {
        final part = MediaPart(
          media: Media(url: 'https://example.com/image.png'),
        );
        final geminiPart = toGeminiPart(part);
        expect(geminiPart.fileData, isNotNull);
        expect(geminiPart.fileData!.mimeType, '');
      },
    );

    test('converts a tool response to a functionResponse', () {
      final part = ToolResponsePart(
        toolResponse: ToolResponse(
          ref: 'ref-1',
          name: 'getWeather',
          output: {'temp': 72},
        ),
      );
      final geminiPart = toGeminiPart(part);
      expect(geminiPart.functionResponse, isNotNull);
      expect(geminiPart.functionResponse!.name, 'getWeather');
      expect(geminiPart.functionResponse!.response, {
        'output': {'temp': 72},
      });
      // No multipart content, so no `parts` should be emitted.
      expect(geminiPart.functionResponse!.toJson().containsKey('parts'), false);
    });

    test(
      'maps multipart tool-response content into functionResponse parts',
      () {
        final part = ToolResponsePart(
          toolResponse: ToolResponse(
            name: 'screenshot',
            output: {'result': 'captured'},
            content: [
              MediaPart(
                media: Media(
                  contentType: 'image/png',
                  url: 'data:image/png;base64,SGVsbG8=',
                ),
              ).toJson(),
            ],
          ),
        );
        final geminiPart = toGeminiPart(part);
        final fnResponse = geminiPart.functionResponse!;
        expect(fnResponse.name, 'screenshot');
        expect(fnResponse.response, {
          'output': {'result': 'captured'},
        });
        final parts = fnResponse.toJson()['parts'] as List;
        expect(parts, hasLength(1));
        expect((parts.first as Map)['inlineData'], isNotNull);
      },
    );
  });

  group('fromGeminiPart', () {
    test('converts inline data to MediaPart', () {
      final part = gcl.Part(
        inlineData: gcl.Blob(mimeType: 'audio/mp3', data: 'SGVsbG8='),
      );
      final geminiPart = fromGeminiPart(part);
      expect(geminiPart, isA<MediaPart>());
      final media = (geminiPart as MediaPart).media;
      expect(media.contentType, 'audio/mp3');
      expect(media.url, 'data:audio/mp3;base64,SGVsbG8=');
    });

    test('converts a functionCall without args to an empty input', () {
      // Gemini omits `args` when it calls a tool that takes no arguments.
      final part = gcl.Part.fromJson({
        'functionCall': {'name': 'noArgTool'},
      });
      final genkitPart = fromGeminiPart(part);
      expect(genkitPart, isA<ToolRequestPart>());
      final toolRequest = (genkitPart as ToolRequestPart).toolRequest;
      expect(toolRequest.name, 'noArgTool');
      expect(toolRequest.input, isNotNull);
      expect(toolRequest.input, isEmpty);
    });
  });

  group('thought handling', () {
    final signatureBytes = utf8.encode('my-signature');
    final signatureBase64 = base64Encode(signatureBytes);

    test('toGeminiPart converts ReasoningPart to thought=true', () {
      final part = ReasoningPart(
        reasoning: 'I am thinking',
        metadata: {'thoughtSignature': signatureBase64},
      );
      final geminiPart = toGeminiPart(part);
      expect(geminiPart.text, 'I am thinking');
      expect(geminiPart.thought, isTrue);
      expect(geminiPart.thoughtSignature, signatureBase64);
    });

    test('toGeminiPart preserves thoughtSignature for TextPart', () {
      final part = TextPart(
        text: 'Just text',
        metadata: {'thoughtSignature': signatureBase64},
      );
      final geminiPart = toGeminiPart(part);
      expect(geminiPart.text, 'Just text');
      // thought defaults to false/null in gcl.Part usually, or false.
      // gcl.Part default is false for boolean fields usually?
      // Actually plugin_impl logic:
      // if (p.isReasoning) ... thought: true
      // if (p.isText) ... thought: thought (which comes from metadata['thought'] == true)
      // Wait, let's double check logic in plugin_impl based on user edits.
      // User removed `thought` from `isText` branch in step 325!
      expect(geminiPart.thought, isNull);
      expect(geminiPart.thoughtSignature, signatureBase64);
    });

    test('toGeminiPart preserves thoughtSignature for ToolRequest', () {
      final part = ToolRequestPart(
        toolRequest: ToolRequest(name: 'tool', input: {}),
        metadata: {'thoughtSignature': signatureBase64},
      );
      final geminiPart = toGeminiPart(part);
      expect(geminiPart.functionCall, isNotNull);
      expect(geminiPart.thought, isNull);
      expect(geminiPart.thoughtSignature, signatureBase64);
    });

    test('fromGeminiPart converts thought=true to ReasoningPart', () {
      final part = gcl.Part(
        text: 'thinking...',
        thought: true,
        thoughtSignature: signatureBase64,
      );
      final genkitPart = fromGeminiPart(part);
      expect(genkitPart, isA<ReasoningPart>());
      expect((genkitPart as ReasoningPart).reasoning, 'thinking...');
      expect(genkitPart.metadata?['thoughtSignature'], signatureBase64);
    });

    test('fromGeminiPart preserves thoughtSignature for normal text', () {
      final part = gcl.Part(
        text: 'hello',
        thought: false,
        thoughtSignature: signatureBase64,
      );
      final genkitPart = fromGeminiPart(part);
      expect(genkitPart, isA<TextPart>());
      expect((genkitPart as TextPart).text, 'hello');
      expect(genkitPart.metadata?['thoughtSignature'], signatureBase64);
    });

    test('fromGeminiPart extracts thoughtSignature from ToolRequest', () {
      final part = gcl.Part(
        functionCall: gcl.FunctionCall(name: 'foo', args: {}),
        thoughtSignature: signatureBase64,
      );
      final genkitPart = fromGeminiPart(part);
      expect(genkitPart, isA<ToolRequestPart>());
      expect(genkitPart.metadata?['thoughtSignature'], signatureBase64);
    });

    test('fromGeminiPart keeps a part with only a thoughtSignature', () {
      final genkitPart = fromGeminiPart(
        gcl.Part(thoughtSignature: signatureBase64),
      );
      expect(genkitPart, isA<TextPart>());
      expect((genkitPart as TextPart).text, isEmpty);
      expect(genkitPart.metadata?['thoughtSignature'], signatureBase64);

      // The signature goes back to the model on the next turn.
      expect(toGeminiPart(genkitPart).thoughtSignature, signatureBase64);
    });

    test(
      'fromGeminiPart keeps a thought part with only a thoughtSignature',
      () {
        final genkitPart = fromGeminiPart(
          gcl.Part(thought: true, thoughtSignature: signatureBase64),
        );
        expect(genkitPart, isA<ReasoningPart>());
        expect((genkitPart as ReasoningPart).reasoning, isEmpty);
        expect(genkitPart.metadata?['thoughtSignature'], signatureBase64);
      },
    );

    test('fromGeminiPart still rejects an empty part', () {
      expect(() => fromGeminiPart(gcl.Part()), throwsUnimplementedError);
    });
  });

  group('toGeminiContent', () {
    test('maps model role to "model"', () {
      final contents = toGeminiContent([
        Message(
          role: Role.model,
          content: [TextPart(text: 'hi')],
        ),
      ]);
      expect(contents.single.role, 'model');
    });

    test('maps user role to "user"', () {
      final contents = toGeminiContent([
        Message(
          role: Role.user,
          content: [TextPart(text: 'hi')],
        ),
      ]);
      expect(contents.single.role, 'user');
    });

    test('maps tool role to "user" for Gemini compatibility', () {
      final contents = toGeminiContent([
        Message(
          role: Role.tool,
          content: [
            ToolResponsePart(
              toolResponse: ToolResponse(name: 'myTool', output: {'ok': true}),
            ),
          ],
        ),
      ]);
      expect(contents.single.role, 'user');
    });
  });

  group('toGeminiRole', () {
    test('model maps to "model"', () {
      expect(toGeminiRole(Role.model), 'model');
    });

    test('user maps to "user"', () {
      expect(toGeminiRole(Role.user), 'user');
    });

    test('tool maps to "user"', () {
      expect(toGeminiRole(Role.tool), 'user');
    });
  });

  group('extractUsage', () {
    test('extracts standard usage', () {
      final usage = gcl.UsageMetadata(
        promptTokenCount: 10,
        candidatesTokenCount: 20,
        totalTokenCount: 30,
      );
      final derived = extractUsage(usage);
      expect(derived!.inputTokens, 10);
      expect(derived.outputTokens, 20);
      expect(derived.totalTokens, 30);
    });

    test('extracts custom tool usage but ignores details arrays', () {
      final usage = gcl.UsageMetadata(
        promptTokenCount: 10,
        candidatesTokenCount: 20,
        totalTokenCount: 30,
        toolUsePromptTokenCount: 5,
      );
      final derived = extractUsage(usage);
      // toolUseTokens: same key as on the Interactions API (as in JS);
      // toolUsePromptTokenCount: the 1.0 key, kept for existing code.
      expect(derived!.custom, {
        'toolUseTokens': 5,
        'toolUsePromptTokenCount': 5,
      });
    });

    test('a zero count keeps only the 1.0 key, as 1.0 sent it', () {
      final derived = extractUsage(
        gcl.UsageMetadata(promptTokenCount: 1, toolUsePromptTokenCount: 0),
      );
      expect(derived!.custom, {'toolUsePromptTokenCount': 0});
    });

    test('custom is empty without tool use tokens', () {
      final derived = extractUsage(gcl.UsageMetadata(promptTokenCount: 1));
      expect(derived!.custom, isEmpty);
    });
  });
}
