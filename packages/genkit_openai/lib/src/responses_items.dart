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

/// Responses API output items as Genkit parts, and back.
///
/// Each part made from an output item keeps the item without its content at
/// `metadata.openai.item`: its envelope. The content lives once, in the part.
/// Replay rebuilds each item from the envelope plus the part's current
/// content, so an edited part is sent as edited and fields the plugin does
/// not know survive unchanged.
library;

import 'dart:convert';

import 'package:genkit/plugin.dart';
import 'package:logging/logging.dart';

import 'converters.dart';

final _logger = Logger('genkit_openai');

/// Key of the plugin's own entry in part and message metadata.
const openAIMetadataKey = 'openai';

/// Key, under [openAIMetadataKey], of a part's item envelope.
const itemMetadataKey = 'item';

/// Key, under [openAIMetadataKey], of a text part's citations.
const annotationsMetadataKey = 'annotations';

/// Key, under [openAIMetadataKey], of the id of the response a model message
/// came from.
const responseIdMetadataKey = 'responseId';

/// Key, under [openAIMetadataKey], of the `previous_response_id` the response
/// a model message came from was chained onto.
const previousResponseIdMetadataKey = 'previousResponseId';

/// Key, under [openAIMetadataKey], of whether a model message's response was
/// stored: the `store` value its request was sent with.
const storedMetadataKey = 'stored';

/// Item types that carry what the caller sends, not what the model produced.
const _inputOnlyItemTypes = {
  'function_call_output',
  'custom_tool_call_output',
  'computer_call_output',
  'local_shell_call_output',
  'shell_call_output',
  'apply_patch_call_output',
  'mcp_approval_response',
  'item_reference',
  'compaction_trigger',
};

/// The parts for one output [item], in order.
///
/// A refusal gives no part: its text is added to [refusals]. A
/// `function_call` item becomes a tool request only when [completed] (the
/// response completed) and [functionCallInput] decodes it; else it becomes a
/// custom part, which is never run or sent back.
List<Part> partsOfItem(
  Map<String, dynamic> item,
  List<String> refusals, {
  required bool completed,
}) {
  switch (item['type']) {
    case 'message':
      final frame = _without(item, const {'content'});
      final parts = <Part>[];
      for (final entry in _entries(item['content'])) {
        switch (entry['type']) {
          case 'output_text':
            final annotations = entry['annotations'];
            parts.add(
              TextPart(
                text: entry['text'] as String? ?? '',
                metadata: _openAI(
                  {
                    ...frame,
                    'content': [
                      _without(entry, const {'text', 'annotations'}),
                    ],
                  },
                  annotations: annotations is List && annotations.isNotEmpty
                      ? annotations
                      : null,
                ),
              ),
            );
          case 'refusal':
            refusals.add(entry['refusal'] as String? ?? '');
          default:
            parts.add(
              CustomPart(
                custom: {
                  openAIMetadataKey: {'type': 'message'},
                },
                metadata: _openAI({
                  ...frame,
                  'content': [entry],
                }),
              ),
            );
        }
      }
      return parts;
    case 'reasoning':
      final summary = _entries(item['summary']);
      if (summary.isEmpty) return [_carrier(item)];
      final frame = _without(item, const {'summary'});
      return [
        for (final entry in summary)
          ReasoningPart(
            reasoning: entry['text'] as String? ?? '',
            metadata: _openAI({
              ...frame,
              'summary': [
                _without(entry, const {'text'}),
              ],
            }),
          ),
      ];
    case 'function_call':
      final arguments = completed ? functionCallInput(item) : null;
      if (arguments == null) return [_carrier(item)];
      return [
        ToolRequestPart(
          toolRequest: ToolRequest(
            ref: item['call_id'] as String?,
            name: item['name'] as String? ?? '',
            input: arguments.input,
          ),
          metadata: _openAI(_without(item, const {'name', 'arguments'})),
        ),
      ];
    case 'image_generation_call'
        when item['result'] is String && (item['result'] as String).isNotEmpty:
      return [imagePart(item)];
    default:
      return [_carrier(item)];
  }
}

/// A custom part that keeps the whole [item] as its envelope.
Part _carrier(Map<String, dynamic> item) => CustomPart(
  custom: {
    openAIMetadataKey: {'type': item['type']},
  },
  metadata: _openAI(item),
);

/// The image of an `image_generation_call` [item] whose `result` is set.
///
/// Its type comes from the image's leading bytes, then `output_format`,
/// then PNG.
MediaPart imagePart(Map<String, dynamic> item) {
  final result = item['result'] as String;
  final contentType =
      _sniffImageType(result) ?? 'image/${item['output_format'] ?? 'png'}';
  return MediaPart(
    media: Media(
      url: 'data:$contentType;base64,$result',
      contentType: contentType,
    ),
    metadata: _openAI(_without(item, const {'result'})),
  );
}

String? _sniffImageType(String base64) {
  final List<int> bytes;
  try {
    // 16 base64 characters decode to the 12 bytes the longest signature needs.
    bytes = base64Decode(base64.length < 16 ? base64 : base64.substring(0, 16));
  } on FormatException {
    return null;
  }
  bool startsWith(List<int> signature, [int offset = 0]) {
    if (bytes.length < offset + signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[offset + i] != signature[i]) return false;
    }
    return true;
  }

  if (startsWith(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return 'image/png';
  }
  if (startsWith(const [0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (startsWith(ascii.encode('GIF8'))) return 'image/gif';
  if (startsWith(ascii.encode('RIFF')) && startsWith(ascii.encode('WEBP'), 8)) {
    return 'image/webp';
  }
  return null;
}

/// The decoded arguments of a `function_call` [item], or null when the item
/// did not complete or its arguments are not JSON.
({Object? input})? functionCallInput(Map<String, dynamic> item) {
  final status = item['status'];
  if (status != null && status != 'completed') return null;
  final arguments = item['arguments'] ?? '';
  if (arguments is! String) return null;
  try {
    return (input: decodeToolArguments(arguments, name: item['name']));
  } on GenkitException {
    return null;
  }
}

/// The decoded complete [arguments] of the tool call [name].
///
/// Empty arguments decode to an empty object. Throws INTERNAL for arguments
/// that are not JSON.
Object? decodeToolArguments(String arguments, {required Object? name}) {
  if (arguments.isEmpty) return <String, dynamic>{};
  try {
    return jsonDecode(arguments);
  } on FormatException catch (e) {
    throw GenkitException(
      'OpenAI returned tool call arguments that are not JSON for "$name".',
      status: StatusCode.internal,
      details: arguments,
      cause: e,
    );
  }
}

/// The input items for a model [message].
///
/// A message item is always sent with role `assistant`. Any other item with
/// a role other than `assistant`, or of an input-only type, is not sent.
///
/// [stateless] is true when the request does not store the response. Then a
/// reasoning item without `encrypted_content` cannot be used by the API, so
/// it is not sent, and the ids of the message's other items are dropped with
/// it: they point at a stored response this request cannot see.
///
/// The API finds a generated image by its id, so one is sent only from a
/// message whose response was stored, and always with its id.
List<Map<String, dynamic>> itemsOfModelMessage(
  Message message, {
  required bool stateless,
}) {
  final stored = switch (message.metadata?[openAIMetadataKey]) {
    {storedMetadataKey: true} => true,
    _ => false,
  };
  final items = <Map<String, dynamic>>[];
  // The item the previous part went into, while the next part may join it.
  Map<String, dynamic>? open;
  bool joins(Map<String, dynamic>? envelope) =>
      open != null &&
      envelope != null &&
      envelope['id'] != null &&
      open['type'] == envelope['type'] &&
      open['id'] == envelope['id'];

  for (final part in message.content) {
    final envelope = envelopeOf(part);
    if (envelope != null && _hasOtherRole(envelope)) {
      open = null;
      continue;
    }
    if (part.isToolRequest) {
      open = null;
      items.add(_functionCall(part.toolRequest!, envelope));
    } else if (part.isReasoning) {
      if (envelope?['type'] != 'reasoning') {
        open = null;
        continue;
      }
      final entry = {
        ..._first(envelope!['summary']) ?? const {'type': 'summary_text'},
        'text': part.reasoning,
      };
      if (joins(envelope)) {
        (open!['summary'] as List).add(entry);
      } else {
        open = {
          ...envelope,
          'summary': [entry],
        };
        items.add(open);
      }
    } else if (part.isCustom) {
      if (envelope == null) {
        open = null;
      } else if (envelope['type'] == 'message') {
        final entries = _entries(envelope['content']);
        if (joins(envelope)) {
          (open!['content'] as List).addAll(entries);
        } else {
          open = {...envelope, 'role': 'assistant', 'content': entries};
          items.add(open);
        }
      } else {
        open = null;
        // A cut-off function call or an image generation without an image is
        // never sent back.
        if (envelope['type'] != 'function_call' &&
            envelope['type'] != 'image_generation_call' &&
            !_isInputOnly(envelope)) {
          items.add({...envelope});
        }
      }
    } else if (part.isMedia) {
      open = null;
      final url = part.media!.url;
      final isData =
          url.startsWith('data:') && GenkitConverter.isBase64DataUrl(url);
      if (envelope?['type'] == 'image_generation_call' && !stored) {
        _logger.warning(
          'Dropping generated image ${envelope!['id']} from a model message: '
          'its response was not stored, so the API cannot find it. Use '
          'store: true for multi-turn image work.',
        );
      } else if (envelope?['type'] == 'image_generation_call') {
        if (envelope!['id'] is String) {
          items.add({
            ...envelope,
            'result': isData ? url.substring(url.indexOf(',') + 1) : null,
          });
        } else {
          _logger.warning(
            'Dropping a generated image from a model message: its item has '
            'no id, so the API cannot find it.',
          );
        }
      } else {
        _logger.warning(
          'Dropping a media part from a model message: the responses '
          'transport sends only generated images back as assistant input.',
        );
      }
    } else if (part.isText || part.isData) {
      final text = part.isText ? part.text! : jsonEncode(part.toJson()['data']);
      if (envelope?['type'] == 'message') {
        final entry = {
          ..._first(envelope!['content']) ?? const {},
          'type': 'output_text',
          'text': text,
          'annotations': _annotationsOf(part) ?? const [],
        };
        if (joins(envelope)) {
          (open!['content'] as List).add(entry);
        } else {
          open = {
            ...envelope,
            'role': 'assistant',
            'content': [entry],
          };
          items.add(open);
        }
      } else {
        final entry = {'type': 'output_text', 'text': text};
        if (open != null && open['type'] == null) {
          (open['content'] as List).add(entry);
        } else {
          open = {
            'role': 'assistant',
            'content': [entry],
          };
          items.add(open);
        }
      }
    } else {
      open = null;
    }
  }

  if (!stateless) return items;
  bool unusable(Map<String, dynamic> item) =>
      item['type'] == 'reasoning' &&
      switch (item['encrypted_content']) {
        final String content => content.isEmpty,
        _ => true,
      };
  if (!items.any(unusable)) return items;
  return [
    for (final item in items)
      if (item['type'] == 'image_generation_call')
        item
      else if (!unusable(item))
        _without(item, const {'id'}),
  ];
}

/// [items] with the `id` dropped from each item whose id an earlier item
/// already has.
///
/// The API finds a generated image only by its id, so a repeated image is
/// not sent at all.
List<Map<String, dynamic>> withoutRepeatedIds(
  List<Map<String, dynamic>> items,
) {
  final seen = <Object>{};
  final result = <Map<String, dynamic>>[];
  for (final item in items) {
    final Object? id = item['id'];
    if (id == null || seen.add(id)) {
      result.add(item);
    } else if (item['type'] == 'image_generation_call') {
      _logger.warning(
        'Dropping generated image $id from a model message: an earlier '
        'message already sends it, and the API rejects it without its id.',
      );
    } else {
      result.add(_without(item, const {'id'}));
    }
  }
  return result;
}

bool _hasOtherRole(Map<String, dynamic> envelope) {
  final type = envelope['type'];
  final role = envelope['role'];
  if (type == 'message' || role == null || role == 'assistant') return false;
  _logger.warning(
    "Not sending a '$type' item from a model message: its role '$role' is "
    'not assistant.',
  );
  return true;
}

bool _isInputOnly(Map<String, dynamic> envelope) {
  final type = envelope['type'];
  if (!_inputOnlyItemTypes.contains(type)) return false;
  _logger.warning(
    "Not sending a '$type' item from a model message: it is an input item, "
    'not model output.',
  );
  return true;
}

List<dynamic>? _annotationsOf(Part part) =>
    switch (part.metadata?[openAIMetadataKey]) {
      {annotationsMetadataKey: final List annotations} => annotations,
      _ => null,
    };

/// The item envelope stored on [part], or null when it has none.
Map<String, dynamic>? envelopeOf(Part part) {
  final openAI = part.metadata?[openAIMetadataKey];
  final item = openAI is Map ? openAI[itemMetadataKey] : null;
  return item is Map ? item.cast<String, dynamic>() : null;
}

Map<String, dynamic> _functionCall(
  ToolRequest request,
  Map<String, dynamic>? envelope,
) {
  final ref = request.ref;
  if (ref == null || ref.isEmpty) {
    throw GenkitException(
      'A tool request needs a ref to be sent to the Responses API.',
      status: StatusCode.invalidArgument,
    );
  }
  return {
    if (envelope?['type'] == 'function_call')
      ...envelope!
    else
      'type': 'function_call',
    'call_id': ref,
    'name': request.name,
    'arguments': jsonEncode(request.input ?? <String, dynamic>{}),
  };
}

Map<String, dynamic> _openAI(Object item, {List<dynamic>? annotations}) => {
  openAIMetadataKey: {
    itemMetadataKey: item,
    annotationsMetadataKey: ?annotations,
  },
};

Map<String, dynamic> _without(Map<String, dynamic> map, Set<String> keys) => {
  for (final MapEntry(:key, :value) in map.entries)
    if (!keys.contains(key)) key: value,
};

Map<String, dynamic>? _first(Object? list) =>
    list is List && list.isNotEmpty && list.first is Map
    ? (list.first as Map).cast<String, dynamic>()
    : null;

List<Map<String, dynamic>> _entries(Object? list) => [
  if (list is List)
    for (final entry in list.whereType<Map>()) entry.cast<String, dynamic>(),
];
