import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'word_scan.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RuVocabApp());
}

class RuVocabApp extends StatelessWidget {
  const RuVocabApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '러시아어 하루 10단어',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1E3A5F),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF5F7FA),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
        ),
      ),
      home: const MainHomeScreen(),
    );
  }
}

// ==========================================
// 데이터 모델 정의
// ==========================================

class DailyWord {
  final int id;
  final String pos;
  final String wordDisplay;
  final String wordTts;
  final String pronunciation;
  final String meaning;
  final String grammarNote;
  final String exampleDisplay;
  final String exampleTts;
  final String exampleKo;

  const DailyWord({
    required this.id,
    required this.pos,
    required this.wordDisplay,
    required this.wordTts,
    required this.pronunciation,
    required this.meaning,
    required this.grammarNote,
    required this.exampleDisplay,
    required this.exampleTts,
    required this.exampleKo,
  });

  factory DailyWord.fromJson(Map<String, dynamic> json) {
    final wDisp = (json['wordDisplay'] as String?) ?? '';
    final eDisp = (json['exampleDisplay'] as String?) ?? '';
    return DailyWord(
      id: json['id'] as int,
      pos: (json['pos'] as String?) ?? '단어',
      wordDisplay: wDisp,
      wordTts: ((json['wordTts'] as String?) ?? wDisp).replaceAll('\u0301', ''),
      pronunciation: (json['pronunciation'] as String?) ?? '',
      meaning: (json['meaning'] as String?) ?? '',
      grammarNote: (json['grammarNote'] as String?) ?? '',
      exampleDisplay: eDisp,
      exampleTts: ((json['exampleTts'] as String?) ?? eDisp).replaceAll('\u0301', ''),
      exampleKo: (json['exampleKo'] as String?) ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'pos': pos,
        'wordDisplay': wordDisplay,
        'wordTts': wordTts,
        'pronunciation': pronunciation,
        'meaning': meaning,
        'grammarNote': grammarNote,
        'exampleDisplay': exampleDisplay,
        'exampleTts': exampleTts,
        'exampleKo': exampleKo,
      };
}

class BasicWord {
  final int id;
  final String category; // numbers | days | weather
  final String wordDisplay;
  final String wordTts;
  final String pronunciation;
  final String meaning;
  final String note;

  const BasicWord({
    required this.id,
    required this.category,
    required this.wordDisplay,
    required this.wordTts,
    required this.pronunciation,
    required this.meaning,
    required this.note,
  });

  factory BasicWord.fromJson(Map<String, dynamic> json) {
    final wDisp = (json['wordDisplay'] as String?) ?? '';
    return BasicWord(
      id: json['id'] as int,
      category: (json['category'] as String?) ?? 'numbers',
      wordDisplay: wDisp,
      wordTts: ((json['wordTts'] as String?) ?? wDisp).replaceAll('\u0301', ''),
      pronunciation: (json['pronunciation'] as String?) ?? '',
      meaning: (json['meaning'] as String?) ?? '',
      note: (json['note'] as String?) ?? '',
    );
  }
}

class WordProgress {
  String status; // 'unseen' | 'learning' | 'mastered'
  String? firstSeenDate;

  WordProgress({
    this.status = 'unseen',
    this.firstSeenDate,
  });

  factory WordProgress.fromJson(Map<String, dynamic> json) {
    return WordProgress(
      status: (json['status'] as String?) ?? 'unseen',
      firstSeenDate: json['firstSeenDate'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'status': status,
        'firstSeenDate': firstSeenDate,
      };
}

// ==========================================
// 러시아어 TTS 서비스 (배속 제어 및 강세 부호 정제)
// ==========================================

class RuTtsService {
  final FlutterTts _tts = FlutterTts();
  bool isRussianAvailable = true;
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    try {
      final avail = await _tts.isLanguageAvailable('ru-RU');
      isRussianAvailable = avail == true;
      if (isRussianAvailable) {
        await _tts.setLanguage('ru-RU');
      }
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      _initialized = true;
    } catch (_) {
      isRussianAvailable = false;
    }
  }

  /// flutter_tts에서 0.50은 Android 네이티브 1.0배속(정속), 0.35는 약 0.7배속에 대응함
  Future<void> speak(String rawText, {bool slow = false}) async {
    if (!_initialized) {
      await init();
    }
    final cleanText = rawText.replaceAll('\u0301', '').trim();
    if (cleanText.isEmpty) return;

    await _tts.stop();
    await _tts.setLanguage('ru-RU');
    await _tts.setSpeechRate(slow ? 0.35 : 0.50);
    await _tts.speak(cleanText);
  }

  Future<void> stop() async {
    await _tts.stop();
  }
}

// ==========================================
// 메인 홈 화면 및 상태 관리
// ==========================================

class MainHomeScreen extends StatefulWidget {
  const MainHomeScreen({super.key});

  @override
  State<MainHomeScreen> createState() => _MainHomeScreenState();
}

class _MainHomeScreenState extends State<MainHomeScreen>
    with WidgetsBindingObserver {
  static const int dailyQuota = 10;
  static const int maxCarryover = 6;

  static const String _kProgressKey = 'ru_vocab_progress_v1';
  static const String _kSnapshotKey = 'ru_vocab_snapshot_v1';
  static const String _kCustomWordsKey = 'ru_vocab_custom_words_v1';
  static const String _kDayOffsetKey = 'ru_vocab_day_offset_v1';
  static const String _kGeminiKeyKey = 'gemini_api_key_v1';
  static const String _kGeminiModelKey = 'gemini_model_v1';

  final RuTtsService _ttsService = RuTtsService();
  SharedPreferences? _prefs;

  bool _loading = true;
  int _currentTab = 0;
  int _dayOffset = 0;

  List<DailyWord> _allDailyWords = [];
  List<BasicWord> _basicWords = [];
  Map<int, WordProgress> _progressMap = {};

  String _snapshotDate = '';
  List<int> _todayWordIds = [];
  Set<int> _todayCarryoverIds = {};
  // 신규 단어를 다 쓴 뒤 빈자리를 채우는 '숙지 완료' 단어 (다시 보기)
  Set<int> _todayReviewIds = {};

  // 복습장 탭 상태
  String _reviewFilter = 'learning'; // learning | mastered
  bool _flashcardMode = false;
  int _flashcardIndex = 0;
  bool _flashcardRevealed = false;
  String _reviewQuery = '';
  List<int>? _shuffledReviewIds;

  // 기초 단어 탭 상태
  String _basicCategory = 'numbers'; // numbers | days | weather

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeApp();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ttsService.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_loading) {
      _checkDateRollover();
    }
  }

  String _effectiveTodayString() {
    final now = DateTime.now().add(Duration(days: _dayOffset));
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _initializeApp() async {
    await _ttsService.init();
    _prefs = await SharedPreferences.getInstance();

    final jsonStr = await rootBundle.loadString('assets/data/vocab_data.json');
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;

    final bundledDaily = (decoded['dailyWords'] as List<dynamic>)
        .map((e) => DailyWord.fromJson(e as Map<String, dynamic>))
        .toList();

    final bundledBasic = (decoded['basicWords'] as List<dynamic>)
        .map((e) => BasicWord.fromJson(e as Map<String, dynamic>))
        .toList();

    _dayOffset = _prefs?.getInt(_kDayOffsetKey) ?? 0;

    // 사용자 추가 단어 로드
    List<DailyWord> customList = [];
    final customRaw = _prefs?.getString(_kCustomWordsKey);
    if (customRaw != null && customRaw.isNotEmpty) {
      final list = jsonDecode(customRaw) as List<dynamic>;
      customList = list
          .map((e) => DailyWord.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    _allDailyWords = [...bundledDaily, ...customList];
    _basicWords = bundledBasic;

    // 학습 진도 로드
    final progRaw = _prefs?.getString(_kProgressKey);
    if (progRaw != null && progRaw.isNotEmpty) {
      final map = jsonDecode(progRaw) as Map<String, dynamic>;
      _progressMap = map.map(
        (k, v) => MapEntry(
          int.parse(k),
          WordProgress.fromJson(v as Map<String, dynamic>),
        ),
      );
    }

    // 스냅샷 로드 및 오늘의 10단어 보장
    final snapRaw = _prefs?.getString(_kSnapshotKey);
    if (snapRaw != null && snapRaw.isNotEmpty) {
      final snap = jsonDecode(snapRaw) as Map<String, dynamic>;
      _snapshotDate = (snap['date'] as String?) ?? '';
      _todayWordIds = ((snap['wordIds'] as List<dynamic>?) ?? [])
          .map((e) => e as int)
          .toList();
      _todayCarryoverIds = ((snap['carryoverIds'] as List<dynamic>?) ?? [])
          .map((e) => e as int)
          .toSet();
      _todayReviewIds = ((snap['reviewIds'] as List<dynamic>?) ?? [])
          .map((e) => e as int)
          .toSet();
    }

    // 정식(릴리스) 앱에서는 날짜 시뮬레이션을 쓰지 않으므로, 예전 버전에서 밀려난
    // 날짜를 실제 날짜로 되돌린다. 미래 날짜로 만들어진 오늘 단어는 그대로 유지한다.
    if (!kDebugMode && _dayOffset != 0) {
      _dayOffset = 0;
      final realToday = _effectiveTodayString();
      if (_snapshotDate.compareTo(realToday) > 0) {
        _snapshotDate = realToday;
      }
      await _saveAllState();
    }

    await _ensureDailySnapshot();

    if (mounted) {
      setState(() {
        _loading = false;
      });
    }
  }

  Future<void> _checkDateRollover() async {
    final today = _effectiveTodayString();
    if (_snapshotDate != today) {
      await _ensureDailySnapshot();
      if (mounted) setState(() {});
    }
  }

  WordProgress _getProgress(int wordId) {
    return _progressMap.putIfAbsent(wordId, () => WordProgress());
  }

  Future<void> _ensureDailySnapshot({bool forceRegenerate = false}) async {
    final today = _effectiveTodayString();
    if (!forceRegenerate &&
        _snapshotDate == today &&
        _todayWordIds.isNotEmpty) {
      return;
    }

    // 1. 기존 노출된 미숙지('learning') 단어 수집 (오래된 순서 우선 정렬로 대기열 정체 방지)
    final learningWords = _allDailyWords.where((w) {
      final p = _getProgress(w.id);
      return p.status == 'learning';
    }).toList();

    learningWords.sort((a, b) {
      final da = _getProgress(a.id).firstSeenDate ?? '';
      final db = _getProgress(b.id).firstSeenDate ?? '';
      return da.compareTo(db);
    });

    // 2. 아직 한 번도 나오지 않은('unseen') 신규 단어 무작위 섞기
    final unseenWords = _allDailyWords.where((w) {
      final p = _getProgress(w.id);
      return p.status == 'unseen';
    }).toList();
    unseenWords.shuffle(Random());

    // 3. 미숙지 단어 이월 상한선(최대 6개) 적용 -> 최소 4개 신규 유입 보장
    final carryoverSelected = learningWords.take(maxCarryover).toList();
    final neededNew = dailyQuota - carryoverSelected.length;
    final newSelected = unseenWords.take(neededNew).toList();

    final combined = <DailyWord>[...carryoverSelected, ...newSelected];

    // 만약 신규 단어 풀이 부족해 총 10개가 안 되면 남은 미숙지 대기열에서 추가 충원
    if (combined.length < dailyQuota &&
        learningWords.length > carryoverSelected.length) {
      final extraNeeded = dailyQuota - combined.length;
      final extraCarryover =
          learningWords.skip(carryoverSelected.length).take(extraNeeded);
      combined.addAll(extraCarryover);
    }

    // 신규 단어까지 모두 소진되어 10개가 안 되면, 숙지 완료한 단어 중 무작위로 골라
    // '다시 보기'로 채운다. (숙지 상태는 바꾸지 않음)
    final reviewSet = <int>{};
    if (combined.length < dailyQuota) {
      final masteredWords = _allDailyWords
          .where((w) => _getProgress(w.id).status == 'mastered')
          .toList()
        ..shuffle(Random());
      for (final w in masteredWords.take(dailyQuota - combined.length)) {
        combined.add(w);
        reviewSet.add(w.id);
      }
    }

    final carrySet = <int>{
      for (final w in combined)
        if (_getProgress(w.id).status == 'learning') w.id,
    };

    // 신규 선정된 단어들을 노출 상태('learning') 및 최초 노출일로 기록
    for (final w in newSelected) {
      final p = _getProgress(w.id);
      p.status = 'learning';
      p.firstSeenDate ??= today;
    }

    _snapshotDate = today;
    _todayWordIds = combined.map((w) => w.id).toList();
    _todayCarryoverIds = carrySet;
    _todayReviewIds = reviewSet;
    _shuffledReviewIds = null;

    await _saveAllState();
  }

  Future<void> _saveAllState() async {
    if (_prefs == null) return;
    final progEnc = _progressMap.map(
      (k, v) => MapEntry(k.toString(), v.toJson()),
    );
    await _prefs!.setString(_kProgressKey, jsonEncode(progEnc));

    final snapEnc = {
      'date': _snapshotDate,
      'wordIds': _todayWordIds,
      'carryoverIds': _todayCarryoverIds.toList(),
      'reviewIds': _todayReviewIds.toList(),
    };
    await _prefs!.setString(_kSnapshotKey, jsonEncode(snapEnc));
    await _prefs!.setInt(_kDayOffsetKey, _dayOffset);
  }

  Future<void> _toggleMastery(int wordId) async {
    final p = _getProgress(wordId);
    final today = _effectiveTodayString();
    p.firstSeenDate ??= today;
    if (p.status == 'mastered') {
      p.status = 'learning';
    } else {
      p.status = 'mastered';
    }
    await _saveAllState();
    if (mounted) setState(() {});
  }

  Future<void> _simulateNextDay() async {
    _dayOffset += 1;
    await _ensureDailySnapshot(forceRegenerate: true);
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('가상 학습 날짜가 $_snapshotDate 로 이동되어 미숙지 이월 및 신규 단어가 갱신되었습니다.'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _resetAllProgress() async {
    _progressMap.clear();
    _dayOffset = 0;
    _snapshotDate = '';
    _todayWordIds = [];
    _todayCarryoverIds = {};
    _todayReviewIds = {};
    _shuffledReviewIds = null;
    await _prefs?.remove(_kProgressKey);
    await _prefs?.remove(_kSnapshotKey);
    await _prefs?.setInt(_kDayOffsetKey, 0);
    await _ensureDailySnapshot(forceRegenerate: true);
    if (mounted) {
      setState(() {
        _flashcardIndex = 0;
        _flashcardRevealed = false;
      });
    }
  }

  int _nextCustomId() =>
      max(9999, _allDailyWords.fold<int>(0, (p, e) => max(p, e.id))) + 1;

  Future<void> _addCustomWord(DailyWord word) => _addCustomWords([word]);

  Future<void> _addCustomWords(List<DailyWord> words) async {
    _allDailyWords.addAll(words);
    final customOnly = _allDailyWords.where((w) => w.id >= 10000).toList();
    await _prefs?.setString(
      _kCustomWordsKey,
      jsonEncode(customOnly.map((e) => e.toJson()).toList()),
    );
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(words.length == 1
              ? '새 단어가 단어 풀에 추가되었습니다.'
              : '새 단어 ${words.length}개가 단어 풀에 추가되었습니다.'),
        ),
      );
    }
  }

  // ------------------------------------------
  // 사진으로 단어 추가 (Gemini)
  // ------------------------------------------

  Future<void> _showInfoDialog(String title, String message) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('확인'),
          ),
        ],
      ),
    );
  }

  /// API 키를 저장했으면 true
  Future<bool> _showApiKeyDialog() async {
    final hadKey = (_prefs?.getString(_kGeminiKeyKey) ?? '').isNotEmpty;
    final keyCtrl =
        TextEditingController(text: _prefs?.getString(_kGeminiKeyKey) ?? '');
    final modelCtrl =
        TextEditingController(text: _prefs?.getString(_kGeminiModelKey) ?? '');

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gemini API 키 설정'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '사진 속 단어를 읽고 뜻과 예문을 만들 때 Google Gemini를 사용해요.\n\n'
                '1. 브라우저에서 aistudio.google.com/apikey 접속\n'
                '2. "Create API key"로 키 만들기\n'
                '3. 만든 키를 아래에 붙여넣기\n\n'
                '키는 이 휴대폰 안에만 저장돼요.',
                style: TextStyle(fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: keyCtrl,
                decoration: const InputDecoration(
                  labelText: 'API 키',
                  hintText: 'AIza로 시작하는 키',
                ),
              ),
              TextField(
                controller: modelCtrl,
                decoration: const InputDecoration(
                  labelText: '모델 이름 (비워 두면 자동)',
                  hintText: 'gemini-flash-latest',
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (hadKey)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              child: const Text('키 삭제'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: const Text('저장'),
          ),
        ],
      ),
    );

    if (action == 'delete') {
      await _prefs?.remove(_kGeminiKeyKey);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('API 키를 삭제했어요.')),
        );
      }
      return false;
    }
    if (action != 'save') return false;

    final key = keyCtrl.text.trim();
    final model = modelCtrl.text.trim();
    if (model.isEmpty) {
      await _prefs?.remove(_kGeminiModelKey);
    } else {
      await _prefs?.setString(_kGeminiModelKey, model);
    }
    if (key.isEmpty) {
      await _prefs?.remove(_kGeminiKeyKey);
      return false;
    }
    await _prefs?.setString(_kGeminiKeyKey, key);
    return true;
  }

  Future<void> _startPhotoScan() async {
    var apiKey = _prefs?.getString(_kGeminiKeyKey) ?? '';
    if (apiKey.isEmpty) {
      final saved = await _showApiKeyDialog();
      if (!saved) return;
      apiKey = _prefs?.getString(_kGeminiKeyKey) ?? '';
    }
    if (!mounted || apiKey.isEmpty) return;

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('인쇄된 러시아어 글자를 찍어 주세요'),
              subtitle: Text('손글씨는 인식하지 않아요. 글자가 선명하고 반듯하게 나오게 찍어 주세요.'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('카메라로 찍기'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('갤러리에서 고르기'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2000,
        maxHeight: 2000,
        imageQuality: 85,
      );
    } catch (e) {
      if (mounted) await _showInfoDialog('사진을 가져오지 못했어요', '$e');
      return;
    }
    if (file == null || !mounted) return;

    final bytes = await file.readAsBytes();
    final mimeType =
        file.path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
    if (!mounted) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Expanded(child: Text('사진 속 단어를 분석하고 있어요...')),
            ],
          ),
        ),
      ),
    );

    ScanResult? result;
    String? error;
    try {
      result = await GeminiWordScanner(
        apiKey: apiKey,
        preferredModel: _prefs?.getString(_kGeminiModelKey),
      ).scan(bytes, mimeType);
    } on GeminiScanException catch (e) {
      error = e.message;
    } catch (e) {
      error = '알 수 없는 오류가 났어요: $e';
    }

    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // 분석 중 창 닫기

    if (error != null) {
      await _showInfoDialog('단어를 가져오지 못했어요', error);
      return;
    }
    if (result == null || result.words.isEmpty) {
      await _showInfoDialog(
        '찾은 단어가 없어요',
        (result?.message.isNotEmpty ?? false)
            ? result!.message
            : '인쇄된 러시아어 글자가 잘 보이도록 다시 찍어 주세요.',
      );
      return;
    }

    final existing =
        _allDailyWords.map((w) => w.wordTts.trim().toLowerCase()).toSet();
    final selected = await Navigator.of(context).push<List<ScannedWord>>(
      MaterialPageRoute(
        builder: (_) => ScanReviewPage(
          words: result!.words,
          existingPlain: existing,
          message: result.message,
        ),
      ),
    );
    if (selected == null || selected.isEmpty) return;

    var nextId = _nextCustomId();
    final newWords = selected.map((s) {
      return DailyWord(
        id: nextId++,
        pos: s.pos,
        wordDisplay: s.wordDisplay,
        wordTts: s.wordDisplay.replaceAll('́', ''),
        pronunciation: s.pronunciation,
        meaning: s.meaning,
        grammarNote: s.grammarNote,
        exampleDisplay: s.exampleDisplay,
        exampleTts: s.exampleDisplay.replaceAll('́', ''),
        exampleKo: s.exampleKo,
      );
    }).toList();
    await _addCustomWords(newWords);
  }

  List<DailyWord> _getExposedWordsFiltered() {
    final exposed = _allDailyWords.where((w) {
      final st = _getProgress(w.id).status;
      if (st != _reviewFilter) return false;
      if (_reviewQuery.trim().isNotEmpty) {
        final q = _reviewQuery.trim().toLowerCase();
        final matchRu = w.wordTts.toLowerCase().contains(q) ||
            w.wordDisplay.toLowerCase().contains(q);
        final matchKo = w.meaning.toLowerCase().contains(q) ||
            w.pronunciation.toLowerCase().contains(q);
        if (!matchRu && !matchKo) return false;
      }
      return true;
    }).toList();

    if (_shuffledReviewIds != null) {
      final orderMap = <int, int>{};
      for (var i = 0; i < _shuffledReviewIds!.length; i++) {
        orderMap[_shuffledReviewIds![i]] = i;
      }
      exposed.sort(
        (a, b) => (orderMap[a.id] ?? 99999).compareTo(orderMap[b.id] ?? 99999),
      );
    }
    return exposed;
  }

  // ==========================================
  // UI 빌드
  // ==========================================

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E3A5F),
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '러시아어 하루 10단어',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            Text(
              _dayOffset == 0
                  ? '기준일: $_snapshotDate'
                  : '테스트 날짜(+$_dayOffset일): $_snapshotDate',
              style: const TextStyle(fontSize: 12, color: Color(0xFFCBD5E1)),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '사진으로 단어 추가',
            icon: const Icon(Icons.document_scanner_outlined),
            onPressed: _startPhotoScan,
          ),
          IconButton(
            tooltip: '새 단어 직접 추가',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: _showAddWordDialog,
          ),
          PopupMenuButton<String>(
            tooltip: '학습 설정',
            onSelected: (value) async {
              if (value == 'next_day') {
                await _simulateNextDay();
              } else if (value == 'reset') {
                _confirmResetDialog();
              } else if (value == 'api_key') {
                await _showApiKeyDialog();
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'api_key',
                child: Text('Gemini API 키 설정 (사진 스캔용)'),
              ),
              // 날짜를 강제로 넘기는 테스트 기능은 개발(디버그) 빌드에서만 보여준다.
              if (kDebugMode)
                const PopupMenuItem(
                  value: 'next_day',
                  child: Text('다음 날 시뮬레이션 (+1일 이월 테스트)'),
                ),
              const PopupMenuItem(
                value: 'reset',
                child: Text('전체 학습 기록 초기화'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_ttsService.isRussianAvailable)
            Container(
              width: double.infinity,
              color: const Color(0xFFFEF3C7),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: const Text(
                '기기에 러시아어(ru-RU) TTS 음성 데이터가 감지되지 않았습니다. 휴대폰 [설정 - 일반 - 글자 읽어주기 - 음성 데이터 설치]에서 러시아어를 추가하면 정확한 발음이 재생됩니다.',
                style: TextStyle(fontSize: 12, color: Color(0xFF92400E)),
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _currentTab,
              children: [
                _buildTodayTab(),
                _buildReviewTab(),
                _buildBasicWordsTab(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentTab,
        onDestinationSelected: (idx) {
          _ttsService.stop();
          setState(() {
            _currentTab = idx;
          });
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.today_outlined),
            selectedIcon: Icon(Icons.today),
            label: '오늘 10단어',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_edu_outlined),
            selectedIcon: Icon(Icons.history_edu),
            label: '전체 복습장',
          ),
          NavigationDestination(
            icon: Icon(Icons.menu_book_outlined),
            selectedIcon: Icon(Icons.menu_book),
            label: '기초 필수단어',
          ),
        ],
      ),
    );
  }

  // ------------------------------------------
  // 탭 1: 오늘의 10단어
  // ------------------------------------------
  Widget _buildTodayTab() {
    final wordMap = {for (final w in _allDailyWords) w.id: w};
    final todayWords = _todayWordIds
        .map((id) => wordMap[id])
        .whereType<DailyWord>()
        .toList();

    final masteredToday = todayWords
        .where((w) => _getProgress(w.id).status == 'mastered')
        .length;
    final carryoverCount = todayWords
        .where((w) => _todayCarryoverIds.contains(w.id))
        .length;
    final reviewCount =
        todayWords.where((w) => _todayReviewIds.contains(w.id)).length;
    final newCount = todayWords.length - carryoverCount - reviewCount;

    final totalUnmasteredPool = _allDailyWords
        .where((w) => _getProgress(w.id).status == 'learning')
        .length;
    final todayUnmastered = todayWords
        .where((w) => _getProgress(w.id).status == 'learning')
        .length;
    final queuedCarryover = max(0, totalUnmasteredPool - todayUnmastered);

    final progressRatio =
        todayWords.isEmpty ? 0.0 : masteredToday / todayWords.length;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: const Color(0xFF1E3A5F),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '오늘의 숙지 현황: $masteredToday / ${todayWords.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${(progressRatio * 100).round()}%',
                      style: const TextStyle(
                        color: Color(0xFF93C5FD),
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: progressRatio,
                    minHeight: 8,
                    backgroundColor: const Color(0xFF334155),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFF38BDF8),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  (queuedCarryover > 0
                          ? '구성: 이월 복습 $carryoverCount개 (상한 $maxCarryover개) · 신규 $newCount개 · 이월 대기열 $queuedCarryover개'
                          : '구성: 이월 복습 $carryoverCount개 · 신규 단어 $newCount개 (미숙지 단어는 내일 우선 배치)') +
                      (reviewCount > 0
                          ? '\n신규 단어를 모두 학습해서, 외운 단어 $reviewCount개를 다시 보기로 넣었어요.'
                          : ''),
                  style: const TextStyle(
                    color: Color(0xFFCBD5E1),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (todayWords.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: Text('표시할 학습 단어가 없습니다.')),
          )
        else
          ...List.generate(todayWords.length, (index) {
            final word = todayWords[index];
            final isCarryover = _todayCarryoverIds.contains(word.id);
            final isReview = _todayReviewIds.contains(word.id);
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _buildWordCard(
                word: word,
                indexNumber: index + 1,
                badgeLabel: isReview
                    ? '다시 보기'
                    : (isCarryover ? '이월 복습' : '신규 단어'),
                isCarryover: isCarryover || isReview,
              ),
            );
          }),
      ],
    );
  }

  Widget _buildWordCard({
    required DailyWord word,
    int? indexNumber,
    String? badgeLabel,
    bool isCarryover = false,
  }) {
    final isMastered = _getProgress(word.id).status == 'mastered';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (indexNumber != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '#$indexNumber',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF334155),
                      ),
                    ),
                  ),
                if (badgeLabel != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: isCarryover
                          ? const Color(0xFFFEF3C7)
                          : const Color(0xFFDBEAFE),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badgeLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isCarryover
                            ? const Color(0xFF92400E)
                            : const Color(0xFF1E40AF),
                      ),
                    ),
                  ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    word.pos,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
                const Spacer(),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _toggleMastery(word.id),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: isMastered
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isMastered
                            ? const Color(0xFF16A34A)
                            : const Color(0xFFCBD5E1),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isMastered
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          size: 16,
                          color: isMastered
                              ? const Color(0xFF15803D)
                              : const Color(0xFF64748B),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          isMastered ? '외웠어요 ✓' : '외웠으면 누르기',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isMastered
                                ? const Color(0xFF15803D)
                                : const Color(0xFF475569),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        word.wordDisplay,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                          letterSpacing: 0.3,
                        ),
                      ),
                      if (word.pronunciation.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            '[${word.pronunciation}]',
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                _buildTtsButtonGroup(word.wordTts),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              word.meaning,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: Color(0xFF1E3A5F),
              ),
            ),
            if (word.grammarNote.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Text(
                  '발음·어형 참고: ${word.grammarNote}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF475569),
                    height: 1.4,
                  ),
                ),
              ),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1, color: Color(0xFFE2E8F0)),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        word.exampleDisplay,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF1E293B),
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        word.exampleKo,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF475569),
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _buildTtsButtonGroup(word.exampleTts),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTtsButtonGroup(String ttsText) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            side: const BorderSide(color: Color(0xFFCBD5E1)),
          ),
          onPressed: () => _ttsService.speak(ttsText, slow: false),
          icon: const Icon(Icons.volume_up, size: 16),
          label: const Text('1.0x', style: TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 4),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            minimumSize: const Size(42, 32),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
            side: const BorderSide(color: Color(0xFFCBD5E1)),
          ),
          onPressed: () => _ttsService.speak(ttsText, slow: true),
          child: const Text('0.7x', style: TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  // ------------------------------------------
  // 탭 2: 전체 복습장 (노출된 모든 단어 + 필터 + 플래시카드)
  // ------------------------------------------
  Widget _buildReviewTab() {
    final allExposed = _allDailyWords
        .where((w) => _getProgress(w.id).status != 'unseen')
        .toList();
    final learningCount = allExposed
        .where((w) => _getProgress(w.id).status == 'learning')
        .length;
    final masteredCount = allExposed
        .where((w) => _getProgress(w.id).status == 'mastered')
        .length;

    final filtered = _getExposedWordsFiltered();
    if (_flashcardIndex >= filtered.length) {
      _flashcardIndex = filtered.isEmpty ? 0 : filtered.length - 1;
    }

    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment<bool>(
                          value: false,
                          icon: Icon(Icons.view_list, size: 18),
                          label: Text('목록 보기'),
                        ),
                        ButtonSegment<bool>(
                          value: true,
                          icon: Icon(Icons.style, size: 18),
                          label: Text('플래시카드'),
                        ),
                      ],
                      selected: {_flashcardMode},
                      onSelectionChanged: (selection) {
                        setState(() {
                          _flashcardMode = selection.first;
                          _flashcardIndex = 0;
                          _flashcardRevealed = false;
                        });
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildFilterChip('learning', '미숙지 ($learningCount)'),
                    const SizedBox(width: 8),
                    _buildFilterChip('mastered', '숙지 완료 ($masteredCount)'),
                  ],
                ),
              ),
              if (!_flashcardMode) ...[
                const SizedBox(height: 10),
                TextField(
                  decoration: InputDecoration(
                    hintText: '러시아어 철자, 발음, 한국어 뜻 검색',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                  ),
                  onChanged: (val) {
                    setState(() {
                      _reviewQuery = val;
                    });
                  },
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0xFFE2E8F0)),
        Expanded(
          child: filtered.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '해당 조건에 맞는 복습 단어가 없습니다.',
                      style: TextStyle(color: Color(0xFF64748B)),
                    ),
                  ),
                )
              : _flashcardMode
                  ? _buildFlashcardView(filtered)
                  : ListView.builder(
                      padding: const EdgeInsets.all(14),
                      itemCount: filtered.length,
                      itemBuilder: (context, idx) {
                        final w = filtered[idx];
                        final p = _getProgress(w.id);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _buildWordCard(
                            word: w,
                            badgeLabel: p.firstSeenDate != null
                                ? '최초 노출 ${p.firstSeenDate}'
                                : null,
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildFilterChip(String key, String label) {
    final selected = _reviewFilter == key;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: selected,
      onSelected: (_) {
        setState(() {
          _reviewFilter = key;
          _flashcardIndex = 0;
          _flashcardRevealed = false;
        });
      },
    );
  }

  Widget _buildFlashcardView(List<DailyWord> cards) {
    final word = cards[_flashcardIndex];
    final isMastered = _getProgress(word.id).status == 'mastered';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '카드 ${_flashcardIndex + 1} / ${cards.length}',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF334155),
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  final ids = cards.map((e) => e.id).toList()..shuffle(Random());
                  setState(() {
                    _shuffledReviewIds = ids;
                    _flashcardIndex = 0;
                    _flashcardRevealed = false;
                  });
                },
                icon: const Icon(Icons.shuffle, size: 18),
                label: const Text('카드 순서 섞기'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      word.pos,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    word.wordDisplay,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '[${word.pronunciation}]',
                    style: const TextStyle(
                      fontSize: 14,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildTtsButtonGroup(word.wordTts),
                  const SizedBox(height: 20),
                  if (!_flashcardRevealed)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonal(
                        onPressed: () {
                          setState(() {
                            _flashcardRevealed = true;
                          });
                        },
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('한국어 뜻과 예문 확인'),
                        ),
                      ),
                    )
                  else ...[
                    const Divider(height: 24),
                    Text(
                      word.meaning,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1E3A5F),
                      ),
                    ),
                    if (word.grammarNote.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        word.grammarNote,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            word.exampleDisplay,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            word.exampleKo,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF475569),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: _buildTtsButtonGroup(word.exampleTts),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _flashcardIndex > 0
                      ? () {
                          setState(() {
                            _flashcardIndex--;
                            _flashcardRevealed = false;
                          });
                        }
                      : null,
                  child: const Text('이전'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: isMastered
                        ? const Color(0xFF15803D)
                        : const Color(0xFF1E3A5F),
                  ),
                  onPressed: () => _toggleMastery(word.id),
                  child: Text(isMastered ? '외웠어요 ✓ (취소)' : '외웠어요'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: _flashcardIndex < cards.length - 1
                      ? () {
                          setState(() {
                            _flashcardIndex++;
                            _flashcardRevealed = false;
                          });
                        }
                      : null,
                  child: const Text('다음'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ------------------------------------------
  // 탭 3: 기초 필수 단어 (숫자 · 요일 · 날씨 상시 조회)
  // ------------------------------------------
  Widget _buildBasicWordsTab() {
    final items =
        _basicWords.where((b) => b.category == _basicCategory).toList();

    return Column(
      children: [
        Container(
          color: Colors.white,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment<String>(
                value: 'numbers',
                label: Text('숫자'),
              ),
              ButtonSegment<String>(
                value: 'days',
                label: Text('요일·시점'),
              ),
              ButtonSegment<String>(
                value: 'weather',
                label: Text('날씨·계절'),
              ),
            ],
            selected: {_basicCategory},
            onSelectionChanged: (sel) {
              setState(() {
                _basicCategory = sel.first;
              });
            },
          ),
        ),
        const Divider(height: 1, color: Color(0xFFE2E8F0)),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: items.length,
            itemBuilder: (context, idx) {
              final item = items[idx];
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.wordDisplay,
                                    style: const TextStyle(
                                      fontSize: 21,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '[${item.pronunciation}]  ·  ${item.meaning}',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF1E3A5F),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _buildTtsButtonGroup(item.wordTts),
                          ],
                        ),
                        if (item.note.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            item.note,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // ------------------------------------------
  // 다이얼로그: 새 단어 추가 및 초기화 확인
  // ------------------------------------------
  void _confirmResetDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('학습 기록 초기화'),
        content: const Text(
          '숙지 여부 기록을 모두 지우고 오늘의 10단어를 새로 뽑을까요? (직접 추가한 단어는 그대로 남습니다.)',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _resetAllProgress();
            },
            child: const Text('초기화'),
          ),
        ],
      ),
    );
  }

  void _showAddWordDialog() {
    final wordCtrl = TextEditingController();
    final pronCtrl = TextEditingController();
    final meaningCtrl = TextEditingController();
    final posCtrl = TextEditingController(text: '명사');
    final noteCtrl = TextEditingController();
    final exRuCtrl = TextEditingController();
    final exKoCtrl = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('새 러시아어 단어 추가'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: wordCtrl,
                decoration: const InputDecoration(
                  labelText: '러시아어 단어 (필수)',
                  hintText: '예: кни́га 또는 книга',
                ),
              ),
              TextField(
                controller: pronCtrl,
                decoration: const InputDecoration(
                  labelText: '한국어 발음 표기',
                  hintText: '예: 끄니가',
                ),
              ),
              TextField(
                controller: meaningCtrl,
                decoration: const InputDecoration(
                  labelText: '한국어 뜻 (필수)',
                  hintText: '예: 책',
                ),
              ),
              TextField(
                controller: posCtrl,
                decoration: const InputDecoration(
                  labelText: '품사',
                  hintText: '명사 / 동사 / 형용사 / 부사 / 표현',
                ),
              ),
              TextField(
                controller: exRuCtrl,
                decoration: const InputDecoration(
                  labelText: '러시아어 예문 (필수)',
                ),
              ),
              TextField(
                controller: exKoCtrl,
                decoration: const InputDecoration(
                  labelText: '예문 한국어 해석 (필수)',
                ),
              ),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: '문법·강세 메모 (선택)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () async {
              final wDisp = wordCtrl.text.trim();
              final mText = meaningCtrl.text.trim();
              final exRu = exRuCtrl.text.trim();
              final exKo = exKoCtrl.text.trim();
              if (wDisp.isEmpty || mText.isEmpty || exRu.isEmpty || exKo.isEmpty) {
                return;
              }
              final nextId = _nextCustomId();
              final newWord = DailyWord(
                id: nextId,
                pos: posCtrl.text.trim().isEmpty ? '단어' : posCtrl.text.trim(),
                wordDisplay: wDisp,
                wordTts: wDisp.replaceAll('\u0301', ''),
                pronunciation: pronCtrl.text.trim(),
                meaning: mText,
                grammarNote: noteCtrl.text.trim(),
                exampleDisplay: exRu,
                exampleTts: exRu.replaceAll('\u0301', ''),
                exampleKo: exKo,
              );
              Navigator.pop(ctx);
              await _addCustomWord(newWord);
            },
            child: const Text('추가'),
          ),
        ],
      ),
    );
  }
}
