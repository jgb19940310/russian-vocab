import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

// ==========================================
// 사진 속 인쇄된 러시아어 단어를 Gemini로 분석해 단어 카드 정보로 만든다.
// ==========================================

class ScannedWord {
  final String pos;
  final String wordDisplay;
  final String pronunciation;
  final String meaning;
  final String grammarNote;
  final String exampleDisplay;
  final String exampleKo;

  const ScannedWord({
    required this.pos,
    required this.wordDisplay,
    required this.pronunciation,
    required this.meaning,
    required this.grammarNote,
    required this.exampleDisplay,
    required this.exampleKo,
  });

  /// 강세 부호를 뺀 소문자 형태 (중복 검사용)
  String get plain => wordDisplay.replaceAll('́', '').trim().toLowerCase();

  factory ScannedWord.fromJson(Map<String, dynamic> json) {
    String s(String key) => (json[key] ?? '').toString().trim();
    return ScannedWord(
      pos: s('pos').isEmpty ? '단어' : s('pos'),
      wordDisplay: s('wordDisplay'),
      pronunciation: s('pronunciation'),
      meaning: s('meaning'),
      grammarNote: s('grammarNote'),
      exampleDisplay: s('exampleDisplay'),
      exampleKo: s('exampleKo'),
    );
  }
}

class ScanResult {
  final List<ScannedWord> words;
  final String message;

  const ScanResult(this.words, this.message);
}

class GeminiScanException implements Exception {
  final String message;

  GeminiScanException(this.message);

  @override
  String toString() => message;
}

class _ModelUnavailable implements Exception {}

class GeminiWordScanner {
  /// 설정에서 모델을 비워 두면 이 순서대로 시도한다.
  static const List<String> defaultModels = [
    'gemini-flash-latest',
    'gemini-3.5-flash-lite',
    'gemini-2.5-flash-lite',
  ];

  static const String _prompt = '''
You are helping a Korean learner of Russian build a vocabulary list.
The image should contain PRINTED Russian text (books, signs, menus, textbooks, screens).
Ignore handwriting completely — if the only Russian text is handwritten, return no words.

Pick up to 20 of the most useful words for a beginner/intermediate learner.
- Give each word in its dictionary form: nouns in nominative singular (plural-only nouns in plural),
  verbs in the infinitive, adjectives in masculine nominative singular.
- Skip proper names, numbers, abbreviations, and bare prepositions/conjunctions/particles.
- No duplicates.

Return ONLY a JSON object, no markdown, in exactly this shape:
{
  "message": "한국어 한 문장: 무엇을 찾았는지, 또는 왜 단어가 없는지",
  "words": [
    {
      "pos": "명사 | 동사 | 형용사 | 부사 | 표현 중 하나",
      "wordDisplay": "Russian word with stress marked by the combining acute accent U+0301 right after the stressed vowel (e.g. кни́га). Do not mark one-syllable words or ё.",
      "pronunciation": "Korean Hangul pronunciation, e.g. 끄니가, 스빠씨바. Use ㄸ/ㅃ/ㄲ for unaspirated т/п/к and reduce unstressed о to 아.",
      "meaning": "짧은 한국어 뜻 (여러 뜻은 쉼표로)",
      "grammarNote": "짧은 한국어 문법/발음 메모 (불규칙 변화, 강세 이동 등). 없으면 빈 문자열",
      "exampleDisplay": "A short, natural Russian example sentence using the word, with stress marks (U+0301)",
      "exampleKo": "예문의 자연스러운 한국어 번역"
    }
  ]
}
''';

  final String apiKey;
  final String? preferredModel;

  GeminiWordScanner({required this.apiKey, this.preferredModel});

  Future<ScanResult> scan(Uint8List imageBytes, String mimeType) async {
    final preferred = preferredModel?.trim() ?? '';
    final models = <String>{
      if (preferred.isNotEmpty) preferred,
      ...defaultModels,
    }.toList();

    for (final model in models) {
      try {
        return await _scanWith(model, imageBytes, mimeType);
      } on _ModelUnavailable {
        continue;
      }
    }
    throw GeminiScanException(
      '사용할 수 있는 Gemini 모델을 찾지 못했어요. 설정에서 모델 이름을 확인해 주세요.',
    );
  }

  Future<ScanResult> _scanWith(
    String model,
    Uint8List imageBytes,
    String mimeType,
  ) async {
    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
    );
    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': _prompt},
            {
              'inline_data': {
                'mime_type': mimeType,
                'data': base64Encode(imageBytes),
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'temperature': 0.2,
      },
    });

    http.Response res;
    try {
      res = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'x-goog-api-key': apiKey,
            },
            body: body,
          )
          .timeout(const Duration(seconds: 90));
    } on TimeoutException {
      throw GeminiScanException('응답이 너무 오래 걸려요. 잠시 후 다시 시도해 주세요.');
    } catch (_) {
      throw GeminiScanException('인터넷에 연결되어 있는지 확인해 주세요.');
    }

    final resText = utf8.decode(res.bodyBytes);
    if (res.statusCode == 404) throw _ModelUnavailable();
    if (res.statusCode == 400 &&
        (resText.contains('API_KEY_INVALID') ||
            resText.contains('API key not valid'))) {
      throw GeminiScanException('API 키가 올바르지 않아요. 메뉴의 "Gemini API 키 설정"에서 다시 입력해 주세요.');
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw GeminiScanException('이 API 키로는 Gemini를 쓸 수 없어요. 키가 맞는지 확인해 주세요.');
    }
    if (res.statusCode == 429) {
      throw GeminiScanException('무료 사용량을 다 썼어요. 잠시(또는 내일) 뒤에 다시 시도해 주세요.');
    }
    if (res.statusCode != 200) {
      throw GeminiScanException('Gemini 오류가 났어요 (코드 ${res.statusCode}). 잠시 후 다시 시도해 주세요.');
    }

    try {
      final data = jsonDecode(resText) as Map<String, dynamic>;
      final candidates = (data['candidates'] as List<dynamic>?) ?? [];
      if (candidates.isEmpty) {
        throw GeminiScanException('사진을 분석하지 못했어요. 다른 사진으로 시도해 주세요.');
      }
      final content =
          (candidates.first as Map<String, dynamic>)['content'] as Map<String, dynamic>?;
      final parts = (content?['parts'] as List<dynamic>?) ?? [];
      var text = parts
          .map((p) => ((p as Map<String, dynamic>)['text'] ?? '').toString())
          .join()
          .trim();
      // 혹시 ```json ... ``` 으로 감싸서 오면 벗겨낸다.
      text = text
          .replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '')
          .replaceFirst(RegExp(r'\s*```$'), '');

      final obj = jsonDecode(text) as Map<String, dynamic>;
      final words = ((obj['words'] as List<dynamic>?) ?? [])
          .whereType<Map<String, dynamic>>()
          .map(ScannedWord.fromJson)
          .where((w) => w.wordDisplay.isNotEmpty && w.meaning.isNotEmpty)
          .toList();
      return ScanResult(words, (obj['message'] ?? '').toString());
    } on GeminiScanException {
      rethrow;
    } catch (_) {
      throw GeminiScanException('Gemini 응답을 읽지 못했어요. 다시 시도해 주세요.');
    }
  }
}

// ==========================================
// 스캔 결과 확인 화면: 추가할 단어를 골라서 돌려준다.
// ==========================================

class ScanReviewPage extends StatefulWidget {
  final List<ScannedWord> words;
  final Set<String> existingPlain;
  final String message;

  const ScanReviewPage({
    super.key,
    required this.words,
    required this.existingPlain,
    required this.message,
  });

  @override
  State<ScanReviewPage> createState() => _ScanReviewPageState();
}

class _ScanReviewPageState extends State<ScanReviewPage> {
  late final List<bool> _checked;

  @override
  void initState() {
    super.initState();
    // 이미 단어장에 있는 단어는 기본으로 선택 해제
    _checked = widget.words
        .map((w) => !widget.existingPlain.contains(w.plain))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final selectedCount = _checked.where((c) => c).length;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E3A5F),
        foregroundColor: Colors.white,
        title: const Text('스캔한 단어 확인'),
        actions: [
          TextButton(
            onPressed: () {
              final allOn = _checked.every((c) => c);
              setState(() {
                for (var i = 0; i < _checked.length; i++) {
                  _checked[i] = !allOn;
                }
              });
            },
            child: Text(
              _checked.every((c) => c) ? '전체 해제' : '전체 선택',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (widget.message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                widget.message,
                style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
              ),
            ),
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text(
              'AI가 만든 뜻과 예문이라 가끔 틀릴 수 있어요. 추가할 단어만 골라 주세요. 추가한 단어는 앞으로 "신규 단어"로 나와요.',
              style: TextStyle(fontSize: 12, color: Color(0xFF92400E)),
            ),
          ),
          ...List.generate(widget.words.length, (i) {
            final w = widget.words[i];
            final exists = widget.existingPlain.contains(w.plain);
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _checked[i] = !_checked[i]),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 10, 14, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Checkbox(
                        value: _checked[i],
                        onChanged: (v) => setState(() => _checked[i] = v ?? false),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 6,
                              children: [
                                Text(
                                  w.wordDisplay,
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                if (w.pronunciation.isNotEmpty)
                                  Text(
                                    '[${w.pronunciation}]',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                Text(
                                  w.pos,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF475569),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              w.meaning,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1E3A5F),
                              ),
                            ),
                            if (w.exampleDisplay.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                w.exampleDisplay,
                                style: const TextStyle(fontSize: 13),
                              ),
                              Text(
                                w.exampleKo,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF475569),
                                ),
                              ),
                            ],
                            if (exists)
                              const Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: Text(
                                  '이미 단어장에 있는 단어예요',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFFB45309),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: 70),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
          child: FilledButton(
            onPressed: selectedCount == 0
                ? null
                : () {
                    final selected = <ScannedWord>[
                      for (var i = 0; i < widget.words.length; i++)
                        if (_checked[i]) widget.words[i],
                    ];
                    Navigator.pop(context, selected);
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text('선택한 $selectedCount개 단어 추가'),
            ),
          ),
        ),
      ),
    );
  }
}
