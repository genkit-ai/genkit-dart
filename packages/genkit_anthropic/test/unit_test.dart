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

import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart' as sdk;
import 'package:genkit/genkit.dart';
import 'package:genkit_anthropic/src/plugin_impl.dart';
import 'package:test/test.dart';

void main() {
  group('toAnthropicMessage', () {
    test('should map user TextPart correctly', () {
      final input = Message(
        role: Role.user,
        content: [TextPart(text: 'Hello')],
      );
      final result = toAnthropicMessage(input);
      expect(result.role, sdk.MessageRole.user);
      final blocks = result.blocks;
      expect(blocks.length, 1);
      expect(blocks.first, isA<sdk.TextInputBlock>());
      expect((blocks.first as sdk.TextInputBlock).text, 'Hello');
    });

    test('should map assistant message correctly', () {
      final input = Message(
        role: Role.model,
        content: [TextPart(text: 'Hi there')],
      );
      final result = toAnthropicMessage(input);
      expect(result.role, sdk.MessageRole.assistant);
      final blocks = result.blocks;
      expect(blocks.length, 1);
      expect(blocks.first, isA<sdk.TextInputBlock>());
    });

    test('should map tool request correctly', () {
      final input = Message(
        role: Role.model,
        content: [
          ToolRequestPart(
            toolRequest: ToolRequest(
              ref: 'call_123',
              name: 'getWeather',
              input: {'location': 'Boston'},
            ),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      expect(result.role, sdk.MessageRole.assistant);
      final blocks = result.blocks;
      expect(blocks.length, 1);
      expect(blocks.first, isA<sdk.ToolUseInputBlock>());
      final toolUse = blocks.first as sdk.ToolUseInputBlock;
      expect(toolUse.id, 'call_123');
      expect(toolUse.name, 'getWeather');
    });

    test('should map tool response correctly', () {
      final input = Message(
        role: Role.tool,
        content: [
          ToolResponsePart(
            toolResponse: ToolResponse(
              ref: 'call_123',
              name: 'getWeather',
              output: {'temperature': 72},
            ),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      expect(result.role, sdk.MessageRole.user);
      final blocks = result.blocks;
      expect(blocks.length, 1);
      expect(blocks.first, isA<sdk.ToolResultInputBlock>());
      final toolResult = blocks.first as sdk.ToolResultInputBlock;
      expect(toolResult.toolUseId, 'call_123');
    });

    test('should map media part with URL', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'https://example.com/image.png',
              contentType: 'image/png',
            ),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final blocks = result.blocks;
      expect(blocks.length, 1);
      expect(blocks.first, isA<sdk.ImageInputBlock>());
    });

    test('should map media part with base64 data URI', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'data:image/jpeg;base64,/9j/4AAQSkZJRg==',
              contentType: 'image/jpeg',
            ),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final blocks = result.blocks;
      expect(blocks.length, 1);
      expect(blocks.first, isA<sdk.ImageInputBlock>());
    });

    test('should map PDF data URI to a base64 document block', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'data:application/pdf;base64,JVBERi0xLjQ=',
              contentType: 'application/pdf',
            ),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final blocks = result.blocks;
      expect(blocks.length, 1);
      final block = blocks.first as sdk.DocumentInputBlock;
      final source = block.source as sdk.Base64PdfSource;
      expect(source.data, 'JVBERi0xLjQ=');
    });

    test('should map PDF data URI without contentType to a document block', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(url: 'data:application/pdf;base64,JVBERi0xLjQ='),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final block = result.blocks.single as sdk.DocumentInputBlock;
      final source = block.source as sdk.Base64PdfSource;
      expect(source.data, 'JVBERi0xLjQ=');
    });

    test('should map remote PDF URL to a URL document source', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'https://example.com/paper.pdf',
              contentType: 'application/pdf',
            ),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final block = result.blocks.single as sdk.DocumentInputBlock;
      final source = block.source as sdk.UrlPdfSource;
      expect(source.url, 'https://example.com/paper.pdf');
    });

    test('should strip media type parameters from PDF contentType', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'https://example.com/paper.pdf',
              contentType: 'application/pdf; charset=utf-8',
            ),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final block = result.blocks.single as sdk.DocumentInputBlock;
      final source = block.source as sdk.UrlPdfSource;
      expect(source.url, 'https://example.com/paper.pdf');
    });

    test('should take image media type from the data URI', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(url: 'data:image/jpeg;base64,/9j/4AAQSkZJRg=='),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final block = result.blocks.single as sdk.ImageInputBlock;
      final source = block.source as sdk.Base64ImageSource;
      expect(source.mediaType, sdk.ImageMediaType.jpeg);
      expect(source.data, '/9j/4AAQSkZJRg==');
    });

    test('should ignore media type parameters in a data URL', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(url: 'data:image/png;charset=utf-8;base64,AAAA'),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final block = result.blocks.single as sdk.ImageInputBlock;
      final source = block.source as sdk.Base64ImageSource;
      expect(source.mediaType, sdk.ImageMediaType.png);
      expect(source.data, 'AAAA');
    });

    test('should use parameter-stripped contentType when data URL has no '
        'media type', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'data:;base64,AAAA',
              contentType: 'image/png; charset=utf-8',
            ),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final block = result.blocks.single as sdk.ImageInputBlock;
      final source = block.source as sdk.Base64ImageSource;
      expect(source.mediaType, sdk.ImageMediaType.png);
      expect(source.data, 'AAAA');
    });

    test('should strip whitespace from a wrapped base64 payload', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(url: 'data:application/pdf;base64,JVBERi0x\nLjQ='),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final block = result.blocks.single as sdk.DocumentInputBlock;
      final source = block.source as sdk.Base64PdfSource;
      expect(source.data, 'JVBERi0xLjQ=');
    });

    test('should throw INVALID_ARGUMENT for a data URL without a comma', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'data:application/pdf',
              contentType: 'application/pdf',
            ),
          ),
        ],
      );
      expect(
        () => toAnthropicMessage(input),
        throwsA(
          isA<GenkitException>().having(
            (e) => e.status,
            'status',
            StatusCode.invalidArgument,
          ),
        ),
      );
    });

    test('should throw INVALID_ARGUMENT for a non-base64 data URL', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'data:application/pdf,%25PDF-1.4',
              contentType: 'application/pdf',
            ),
          ),
        ],
      );
      expect(
        () => toAnthropicMessage(input),
        throwsA(
          isA<GenkitException>().having(
            (e) => e.status,
            'status',
            StatusCode.invalidArgument,
          ),
        ),
      );
    });

    test('should throw INVALID_ARGUMENT for a remote URL with unsupported '
        'contentType', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'https://example.com/notes.txt',
              contentType: 'text/plain',
            ),
          ),
        ],
      );
      expect(
        () => toAnthropicMessage(input),
        throwsA(
          isA<GenkitException>().having(
            (e) => e.status,
            'status',
            StatusCode.invalidArgument,
          ),
        ),
      );
    });

    test('should map remote URL without contentType to an image URL block', () {
      final input = Message(
        role: Role.user,
        content: [MediaPart(media: Media(url: 'https://example.com/picture'))],
      );
      final result = toAnthropicMessage(input);
      final block = result.blocks.single as sdk.ImageInputBlock;
      final source = block.source as sdk.UrlImageSource;
      expect(source.url, 'https://example.com/picture');
    });

    test('should prefer the data URL mime over contentType', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'data:image/jpeg;base64,/9j/4AAQSkZJRg==',
              contentType: 'image/png',
            ),
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      final block = result.blocks.single as sdk.ImageInputBlock;
      final source = block.source as sdk.Base64ImageSource;
      expect(source.mediaType, sdk.ImageMediaType.jpeg);
    });

    test('should treat media types case-insensitively', () {
      final pdfInput = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'https://example.com/paper.pdf',
              contentType: 'Application/PDF',
            ),
          ),
        ],
      );
      final pdfBlock =
          toAnthropicMessage(pdfInput).blocks.single as sdk.DocumentInputBlock;
      expect(pdfBlock.source, isA<sdk.UrlPdfSource>());

      final imageInput = Message(
        role: Role.user,
        content: [
          MediaPart(media: Media(url: 'data:IMAGE/JPEG;base64,/9j/4AAQ=')),
        ],
      );
      final imageBlock =
          toAnthropicMessage(imageInput).blocks.single as sdk.ImageInputBlock;
      expect(
        (imageBlock.source as sdk.Base64ImageSource).mediaType,
        sdk.ImageMediaType.jpeg,
      );
    });

    for (final (mime, expected) in [
      ('image/png', sdk.ImageMediaType.png),
      ('image/jpeg', sdk.ImageMediaType.jpeg),
      ('image/jpg', sdk.ImageMediaType.jpeg),
      ('image/gif', sdk.ImageMediaType.gif),
      ('image/webp', sdk.ImageMediaType.webp),
    ]) {
      test('should map $mime data URI to ${expected.name} media type', () {
        final input = Message(
          role: Role.user,
          content: [MediaPart(media: Media(url: 'data:$mime;base64,AAAA'))],
        );
        final result = toAnthropicMessage(input);
        final block = result.blocks.single as sdk.ImageInputBlock;
        expect((block.source as sdk.Base64ImageSource).mediaType, expected);
      });
    }

    test('should throw INVALID_ARGUMENT for unsupported media types', () {
      final input = Message(
        role: Role.user,
        content: [
          MediaPart(
            media: Media(
              url: 'data:text/plain;base64,aGVsbG8=',
              contentType: 'text/plain',
            ),
          ),
        ],
      );
      expect(
        () => toAnthropicMessage(input),
        throwsA(
          isA<GenkitException>().having(
            (e) => e.status,
            'status',
            StatusCode.invalidArgument,
          ),
        ),
      );
    });

    test('should send a signed ReasoningPart back as a thinking block', () {
      final input = Message(
        role: Role.model,
        content: [
          ReasoningPart(
            reasoning: 'thinking...',
            metadata: {'thoughtSignature': 'sig_123'},
          ),
          TextPart(text: 'Hello'),
        ],
      );
      final result = toAnthropicMessage(input);
      expect(result.blocks.length, 2);

      // Anthropic requires the thinking block first in the assistant turn.
      final thinking = result.blocks.first.toJson();
      expect(thinking['type'], 'thinking');
      expect(thinking['thinking'], 'thinking...');
      expect(thinking['signature'], 'sig_123');
    });

    test('should send a redacted ReasoningPart back as a redacted block', () {
      final input = Message(
        role: Role.model,
        content: [
          ReasoningPart(
            reasoning: '',
            metadata: {'redactedThinking': 'opaque_payload'},
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      expect(result.blocks.length, 1);

      final redacted = result.blocks.first.toJson();
      expect(redacted['type'], 'redacted_thinking');
      expect(redacted['data'], 'opaque_payload');
    });

    test('a part claiming both keys is sent as the redacted block', () {
      // Only reachable from a hand-built part: the two keys land on disjoint
      // part types coming back from the API. Redacted wins because its
      // payload is the half that cannot be reconstructed - a thought whose
      // signature was lost can be produced again, an opaque payload cannot.
      final input = Message(
        role: Role.model,
        content: [
          ReasoningPart(
            reasoning: 'a real thought',
            metadata: {
              'thoughtSignature': 'sig_123',
              'redactedThinking': 'opaque_payload',
            },
          ),
        ],
      );

      final result = toAnthropicMessage(input);
      expect(result.blocks.length, 1);

      final block = result.blocks.first.toJson();
      expect(block['type'], 'redacted_thinking');
      expect(block['data'], 'opaque_payload');
    });

    test('should drop a ReasoningPart with no signature', () {
      // Anthropic rejects an unsigned thinking block, so dropping it is the
      // only recoverable option.
      final input = Message(
        role: Role.model,
        content: [
          ReasoningPart(reasoning: 'thinking...'),
          TextPart(text: 'Hello'),
        ],
      );
      final result = toAnthropicMessage(input);
      expect(result.blocks.length, 1);
      expect(result.blocks.first, isA<sdk.TextInputBlock>());
    });

    test('should filter ReasoningPart from a user message', () {
      // Thinking blocks are only valid on assistant turns.
      final input = Message(
        role: Role.user,
        content: [
          TextPart(text: 'Hello'),
          ReasoningPart(
            reasoning: 'thinking...',
            metadata: {'thoughtSignature': 'sig_123'},
          ),
        ],
      );
      final result = toAnthropicMessage(input);
      expect(result.blocks.length, 1); // Should only have TextPart
    });
  });

  group('fromAnthropicMessage', () {
    test('should map TextBlock to TextPart', () {
      final input = sdk.Message(
        id: 'msg_123',
        role: sdk.MessageRole.assistant,
        content: [sdk.TextBlock(text: 'Hello')],
        model: 'claude-3-5-sonnet',
        usage: sdk.Usage(inputTokens: 10, outputTokens: 5),
      );

      final result = fromAnthropicMessage(input);
      expect(result.content.length, 1);
      expect(result.text, 'Hello');
    });

    test('should map ToolUseBlock to ToolRequestPart', () {
      final input = sdk.Message(
        id: 'msg_123',
        role: sdk.MessageRole.assistant,
        content: [
          sdk.ToolUseBlock(
            id: 'call_123',
            name: 'getWeather',
            input: {'location': 'Boston'},
          ),
        ],
        model: 'claude-3-5-sonnet',
        usage: sdk.Usage(inputTokens: 10, outputTokens: 5),
      );

      final result = fromAnthropicMessage(input);
      expect(result.content.length, 1);
      final part = result.content.first;
      expect(part.isToolRequest, true);
      expect(part.toolRequest!.name, 'getWeather');
      expect(part.toolRequest!.ref, 'call_123');
    });

    test('should map ThinkingBlock to ReasoningPart with thoughtSignature', () {
      final input = sdk.Message(
        id: 'msg_123',
        role: sdk.MessageRole.assistant,
        content: [
          sdk.ThinkingBlock(thinking: 'Hmm', signature: 'sig_123'),
          sdk.TextBlock(text: 'Hello'),
        ],
        model: 'claude-3-5-sonnet',
        usage: sdk.Usage(inputTokens: 10, outputTokens: 5),
      );

      final result = fromAnthropicMessage(input);
      expect(result.content.length, 2);

      // Use JSON check for ReasoningPart due to schemantic type erasure in generic lists
      final reasoningPart = result.content[0].toJson();
      expect(reasoningPart['reasoning'], 'Hmm');
      expect(
        (reasoningPart['metadata'] as Map?)?['thoughtSignature'],
        'sig_123',
      );

      final textPart = result.content[1].toJson();
      expect(textPart['text'], 'Hello');
    });

    test('should map RedactedThinkingBlock to a CustomPart', () {
      final input = sdk.Message(
        id: 'msg_123',
        role: sdk.MessageRole.assistant,
        content: [
          sdk.RedactedThinkingBlock(data: 'opaque_payload'),
          sdk.TextBlock(text: 'Hello'),
        ],
        model: 'claude-3-5-sonnet',
        usage: sdk.Usage(inputTokens: 10, outputTokens: 5),
      );

      final result = fromAnthropicMessage(input);
      // The empty-text filter must not swallow the payload-only part.
      expect(result.content.length, 2);

      // A CustomPart, matching Genkit JS: there is no reasoning text to
      // carry, so consumers do not see an empty ReasoningPart either.
      expect(result.content[0].custom?['redactedThinking'], 'opaque_payload');
      expect(result.content[0].isReasoning, isFalse);
    });

    test('should round-trip thinking blocks back onto the wire unmodified', () {
      final original = sdk.Message(
        id: 'msg_123',
        role: sdk.MessageRole.assistant,
        content: [
          sdk.ThinkingBlock(thinking: 'Hmm', signature: 'sig_123'),
          sdk.RedactedThinkingBlock(data: 'opaque_payload'),
          sdk.TextBlock(text: 'Hello'),
        ],
        model: 'claude-3-5-sonnet',
        usage: sdk.Usage(inputTokens: 10, outputTokens: 5),
      );

      final blocks = toAnthropicMessage(fromAnthropicMessage(original)).blocks;
      expect(blocks.length, 3);
      expect(blocks[0].toJson(), original.content[0].toJson());
      expect(blocks[1].toJson(), original.content[1].toJson());
      expect(blocks[2].toJson()['type'], 'text');
    });

    test('should map return_output tool to TextPart with JSON', () {
      final input = sdk.Message(
        id: 'msg_123',
        role: sdk.MessageRole.assistant,
        content: [
          sdk.ToolUseBlock(
            id: 'call_123',
            name: 'return_output',
            input: {'name': 'John', 'age': 30},
          ),
        ],
        model: 'claude-3-5-sonnet',
        usage: sdk.Usage(inputTokens: 10, outputTokens: 5),
      );

      final result = fromAnthropicMessage(input);
      expect(result.content.length, 1);
      final parsed = jsonDecode(result.text) as Map<String, dynamic>;
      expect(parsed['name'], 'John');
      expect(parsed['age'], 30);
    });

    test('should filter out empty/unknown blocks', () {
      final input = sdk.Message(
        id: 'msg_123',
        role: sdk.MessageRole.assistant,
        content: [
          sdk.TextBlock(text: ''),
          sdk.TextBlock(text: 'Hello'),
        ],
        model: 'claude-3-5-sonnet',
        usage: sdk.Usage(inputTokens: 10, outputTokens: 5),
      );

      final result = fromAnthropicMessage(input);
      expect(result.content.length, 1);
      expect(result.text, 'Hello');
    });
  });

  group('toAnthropicTool', () {
    test('converts tool with full schema', () {
      final tool = ToolDefinition(
        name: 'getWeather',
        description: 'Get weather for a location',
        inputSchema: {
          'type': 'object',
          'properties': {
            'location': {'type': 'string'},
          },
        },
      );
      final result = toAnthropicTool(tool);
      expect(result, isA<sdk.CustomToolDefinition>());
      final custom = result as sdk.CustomToolDefinition;
      expect(custom.tool.name, 'getWeather');
      expect(custom.tool.description, 'Get weather for a location');
    });

    test('adds type:object when missing', () {
      final tool = ToolDefinition(
        name: 'testTool',
        description: 'A test tool',
        inputSchema: {
          'properties': {
            'param': {'type': 'string'},
          },
        },
      );
      final result = toAnthropicTool(tool);
      final custom = result as sdk.CustomToolDefinition;
      final schema = custom.tool.inputSchema.toJson();
      expect(schema['type'], 'object');
    });

    test('handles null inputSchema', () {
      final tool = ToolDefinition(
        name: 'simpleTool',
        description: 'A simple tool',
      );
      final result = toAnthropicTool(tool);
      final custom = result as sdk.CustomToolDefinition;
      final schema = custom.tool.inputSchema.toJson();
      expect(schema['type'], 'object');
    });

    test('promotes a recursive root definition and keeps its \$defs', () {
      const node = {
        'type': 'object',
        'properties': {
          'name': {'type': 'string'},
          'children': {
            'type': 'array',
            'items': {r'$ref': r'#/$defs/Node'},
          },
        },
      };
      final tool = ToolDefinition(
        name: 'walkTree',
        description: 'Walks a tree of nodes',
        inputSchema: {
          r'$ref': r'#/$defs/Node',
          r'$defs': {'Node': node},
        },
      );
      final custom = toAnthropicTool(tool) as sdk.CustomToolDefinition;
      final schema = custom.tool.inputSchema.toJson();
      expect(schema['type'], 'object');
      expect(schema['properties'], node['properties']);
      expect(schema[r'$defs'], {'Node': node});
      expect(schema.containsKey(r'$ref'), isFalse);
    });

    test('sends a schema whose \$refs do not resolve as authored', () {
      const inputSchema = {
        'type': 'object',
        'properties': {
          'item': {r'$ref': r'#/$defs/Missing'},
        },
      };
      final tool = ToolDefinition(
        name: 'mcpTool',
        description: 'A tool with an unresolved ref',
        inputSchema: inputSchema,
      );
      final custom = toAnthropicTool(tool) as sdk.CustomToolDefinition;
      final schema = custom.tool.inputSchema.toJson();
      expect(schema['properties'], inputSchema['properties']);
    });
  });

  group('convertSystemMessage', () {
    test('converts normal system message', () {
      final msg = Message(
        role: Role.system,
        content: [TextPart(text: 'You are helpful.')],
      );
      final result = convertSystemMessage(msg);
      expect(result, isNotNull);
      expect(result, isA<sdk.TextSystemPrompt>());
      expect((result! as sdk.TextSystemPrompt).text, 'You are helpful.');
    });

    test('returns null for empty system message', () {
      final msg = Message(role: Role.system, content: []);
      final result = convertSystemMessage(msg);
      expect(result, isNull);
    });
  });

  group('mapFinishReason', () {
    test('maps endTurn to stop', () {
      expect(mapFinishReason(sdk.StopReason.endTurn), FinishReason.stop);
    });

    test('maps maxTokens to length', () {
      expect(mapFinishReason(sdk.StopReason.maxTokens), FinishReason.length);
    });

    test('maps stopSequence to stop', () {
      expect(mapFinishReason(sdk.StopReason.stopSequence), FinishReason.stop);
    });

    test('maps toolUse to stop', () {
      expect(mapFinishReason(sdk.StopReason.toolUse), FinishReason.stop);
    });

    test('maps pauseTurn to stop', () {
      expect(mapFinishReason(sdk.StopReason.pauseTurn), FinishReason.stop);
    });

    test('maps compaction to stop', () {
      expect(mapFinishReason(sdk.StopReason.compaction), FinishReason.stop);
    });

    test('maps modelContextWindowExceeded to length', () {
      expect(
        mapFinishReason(sdk.StopReason.modelContextWindowExceeded),
        FinishReason.length,
      );
    });

    test('maps refusal to blocked', () {
      expect(mapFinishReason(sdk.StopReason.refusal), FinishReason.blocked);
    });

    test('maps null to unknown', () {
      expect(mapFinishReason(null), FinishReason.unknown);
    });
  });

  group('mapUsage', () {
    test('maps normal usage', () {
      final usage = sdk.Usage(inputTokens: 100, outputTokens: 50);
      final result = mapUsage(usage);
      expect(result.inputTokens, 100);
      expect(result.outputTokens, 50);
      expect(result.totalTokens, 150);
    });

    test('maps null usage to zeros', () {
      final result = mapUsage(null);
      expect(result.inputTokens, 0);
      expect(result.outputTokens, 0);
      expect(result.totalTokens, 0);
    });
  });
}
